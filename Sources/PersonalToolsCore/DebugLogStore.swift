import Foundation

/// Fixed location and port for the on-machine debug log.
///
/// The port is intentionally not 7242 or 7772. The service binds 127.0.0.1
/// only. The directory is the one the user asked for; tests pass a temp root.
public enum DebugLogLocation {
    public static let defaultRootPath = "/Users/yuanguanglong/Documents/grok/debug-logs"
    public static let defaultPort: UInt16 = 9473

    public static var defaultRoot: URL {
        URL(fileURLWithPath: defaultRootPath, isDirectory: true)
    }
}

public struct DebugSession: Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var createdAt: String
    public var logPath: String
    public var incomingPath: String

    public init(id: String, name: String, createdAt: String, logPath: String, incomingPath: String) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.logPath = logPath
        self.incomingPath = incomingPath
    }
}

public struct DebugLogIndex: Equatable, Sendable, Codable {
    public var currentSessionID: String?
    public var sessions: [DebugSession]

    public init(currentSessionID: String? = nil, sessions: [DebugSession] = []) {
        self.currentSessionID = currentSessionID
        self.sessions = sessions
    }
}

public enum DebugLogError: Error, Equatable {
    case invalidSessionID
    case emptyBody
    case invalidJSON
    case eventTooLarge
    case bodyTooLarge
    case sessionNotFound
}

/// NDJSON sessions on disk.
///
/// HTTP ingest and the append-only `incoming.ndjson` file both land in
/// `log.ndjson`. An incoming line is consumed only when it ends with a newline.
/// A partial last line stays in the file. One session log rotates to
/// `log.ndjson.1` after `maxSessionBytes`.
public final class DebugLogStore {
    public let root: URL
    public let maxEventBytes: Int
    public let maxSessionBytes: Int

    private let lock = NSLock()
    private let indexURL: URL

    public init(
        root: URL,
        maxEventBytes: Int = 64 * 1024,
        maxSessionBytes: Int = 5 * 1024 * 1024
    ) throws {
        self.root = root
        self.maxEventBytes = maxEventBytes
        self.maxSessionBytes = maxSessionBytes
        indexURL = root.appendingPathComponent("sessions.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public func index() -> DebugLogIndex {
        lock.lock()
        defer { lock.unlock() }
        return loadIndex()
    }

    public func currentSession() -> DebugSession? {
        let snapshot = index()
        guard let id = snapshot.currentSessionID else { return snapshot.sessions.last }
        return snapshot.sessions.first { $0.id == id } ?? snapshot.sessions.last
    }

    @discardableResult
    public func createSession(name: String? = nil, id requestedID: String? = nil, now: Date = Date()) throws -> DebugSession {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = loadIndex()
        let id: String
        if let requestedID {
            guard Self.isValidSessionID(requestedID) else { throw DebugLogError.invalidSessionID }
            id = requestedID
        } else {
            id = Self.uniqueID(now: now, existing: Set(snapshot.sessions.map(\.id)))
        }
        if let existing = snapshot.sessions.first(where: { $0.id == id }) {
            snapshot.currentSessionID = id
            try saveIndex(snapshot)
            return existing
        }
        let createdAt = Self.timestamp(now)
        let session = try makeSessionUnlocked(id: id, name: name ?? "会话 \(Self.clock(now))", createdAt: createdAt)
        snapshot.sessions.append(session)
        snapshot.currentSessionID = id
        try saveIndex(snapshot)
        return session
    }

    /// Accept one JSON object or NDJSON (one JSON object per line).
    /// Creates the session directory when the id is new.
    @discardableResult
    public func ingest(sessionID: String, body: Data) throws -> Int {
        if body.count > 1024 * 1024 {
            throw DebugLogError.bodyTooLarge
        }
        let objects = try Self.events(from: body, maxEventBytes: maxEventBytes)
        lock.lock()
        defer { lock.unlock() }
        let session = try ensureSessionUnlocked(id: sessionID)
        return try appendUnlocked(objects, to: session, now: Date())
    }

    /// Move complete incoming lines into the official log. A trailing partial
    /// line is left where the writer put it.
    @discardableResult
    public func drainIncoming(sessionID: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let snapshot = loadIndex()
        guard let session = snapshot.sessions.first(where: { $0.id == sessionID }) else {
            return 0
        }
        return try drainUnlocked(session)
    }

    public func drainAllIncoming() throws -> Int {
        let ids = index().sessions.map(\.id)
        var total = 0
        for id in ids {
            total += try drainIncoming(sessionID: id)
        }
        return total
    }

    public func readLines(sessionID: String, query: String? = nil, hypothesisID: String? = nil) throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let snapshot = loadIndex()
        guard let session = snapshot.sessions.first(where: { $0.id == sessionID }) else {
            throw DebugLogError.sessionNotFound
        }
        guard FileManager.default.fileExists(atPath: session.logPath) else { return [] }
        let data = try Data(contentsOf: URL(fileURLWithPath: session.logPath))
        let text = String(decoding: data, as: UTF8.self)
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hypothesis = hypothesisID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw)
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            if let needle, !needle.isEmpty, !line.localizedCaseInsensitiveContains(needle) {
                return nil
            }
            if let hypothesis, !hypothesis.isEmpty {
                guard let object = Self.parseObject(Data(line.utf8)),
                      let value = object["hypothesisId"] as? String,
                      value == hypothesis else {
                    return nil
                }
            }
            return line
        }
    }

    /// Empty the session files and the rotation, and keep the session itself.
    public func clear(sessionID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var snapshot = loadIndex()
        guard let session = snapshot.sessions.first(where: { $0.id == sessionID }) else {
            throw DebugLogError.sessionNotFound
        }
        try writeAtomically(Data(), to: URL(fileURLWithPath: session.logPath))
        let rotated = URL(fileURLWithPath: session.logPath).appendingPathExtension("1")
        if FileManager.default.fileExists(atPath: rotated.path) {
            try FileManager.default.removeItem(at: rotated)
        }
        try writeAtomically(Data(), to: URL(fileURLWithPath: session.incomingPath))
        try writeAtomically(Data("0".utf8), to: Self.offsetURL(for: session))
        try writeAtomically(Data("{\"nextSeq\":0}\n".utf8), to: Self.metaURL(for: session))
        snapshot.currentSessionID = sessionID
        try saveIndex(snapshot)
    }

    public func rotatedLogPath(for session: DebugSession) -> String? {
        let url = URL(fileURLWithPath: session.logPath).appendingPathExtension("1")
        return FileManager.default.fileExists(atPath: url.path) ? url.path : nil
    }

    public static func isValidSessionID(_ id: String) -> Bool {
        guard (1...64).contains(id.count) else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            CharacterSet.sessionID.contains(scalar)
        }
    }

    // MARK: - Unlocked

    private func ensureSessionUnlocked(id: String) throws -> DebugSession {
        guard Self.isValidSessionID(id) else { throw DebugLogError.invalidSessionID }
        var snapshot = loadIndex()
        if let existing = snapshot.sessions.first(where: { $0.id == id }) {
            return existing
        }
        let session = try makeSessionUnlocked(id: id, name: "会话 \(id)", createdAt: Self.timestamp(Date()))
        snapshot.sessions.append(session)
        if snapshot.currentSessionID == nil {
            snapshot.currentSessionID = id
        }
        try saveIndex(snapshot)
        return session
    }

    private func makeSessionUnlocked(id: String, name: String, createdAt: String) throws -> DebugSession {
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let logURL = directory.appendingPathComponent("log.ndjson")
        let incomingURL = directory.appendingPathComponent("incoming.ndjson")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            _ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if !FileManager.default.fileExists(atPath: incomingURL.path) {
            _ = FileManager.default.createFile(atPath: incomingURL.path, contents: nil)
        }
        return DebugSession(
            id: id,
            name: name,
            createdAt: createdAt,
            logPath: logURL.path,
            incomingPath: incomingURL.path
        )
    }

    private func drainUnlocked(_ session: DebugSession) throws -> Int {
        let incomingURL = URL(fileURLWithPath: session.incomingPath)
        guard FileManager.default.fileExists(atPath: incomingURL.path) else { return 0 }
        let data = try Data(contentsOf: incomingURL)
        let offsetURL = Self.offsetURL(for: session)
        var offset = readOffset(offsetURL)
        if offset > data.count || offset < 0 {
            offset = 0
        }
        if offset >= data.count {
            return 0
        }
        let slice = data.subdata(in: offset..<data.count)
        guard let newline = slice.lastIndex(of: 0x0A) else {
            return 0
        }
        let completeCount = slice.distance(from: slice.startIndex, to: newline) + 1
        let complete = slice.prefix(completeCount)
        let text = String(decoding: complete, as: UTF8.self)
        var objects: [[String: Any]] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let lineData = line.data(using: .utf8) else { continue }
            if lineData.count > maxEventBytes { continue }
            guard let object = Self.parseObject(lineData) else { continue }
            objects.append(object)
        }
        let accepted = try appendUnlocked(objects, to: session, now: Date())
        let newOffset = offset + completeCount
        let latest = try Data(contentsOf: incomingURL)
        // Compact only when nothing was appended while we parsed. The unfinished
        // tail stays. A concurrent append is left in place and picked up next time.
        if latest.count == data.count {
            let tailStart = data.index(data.startIndex, offsetBy: newOffset)
            let tail = data.subdata(in: tailStart..<data.endIndex)
            try writeAtomically(tail, to: incomingURL)
            try writeAtomically(Data("0".utf8), to: offsetURL)
        } else {
            try writeAtomically(Data(String(newOffset).utf8), to: offsetURL)
        }
        return accepted
    }

    @discardableResult
    private func appendUnlocked(_ objects: [[String: Any]], to session: DebugSession, now: Date) throws -> Int {
        if objects.isEmpty { return 0 }
        let logURL = URL(fileURLWithPath: session.logPath)
        let receivedAt = Self.timestamp(now)
        var seq = readSeq(Self.metaURL(for: session))
        var payload = Data()
        for object in objects {
            seq += 1
            var record = object
            record["seq"] = seq
            record["receivedAt"] = receivedAt
            let line = try Self.encodeLine(record)
            if line.count > maxEventBytes {
                throw DebugLogError.eventTooLarge
            }
            payload.append(line)
        }
        try rotateIfNeeded(logURL: logURL, incomingBytes: payload.count)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            _ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: logURL)
        defer { handle.closeFile() }
        handle.seekToEndOfFile()
        handle.write(payload)
        try handle.synchronize()
        try writeAtomically(Data("{\"nextSeq\":\(seq)}\n".utf8), to: Self.metaURL(for: session))
        return objects.count
    }

    private func rotateIfNeeded(logURL: URL, incomingBytes: Int) throws {
        let size = fileSize(logURL)
        guard size > 0, size + incomingBytes > maxSessionBytes else { return }
        let backup = logURL.appendingPathExtension("1")
        if FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.removeItem(at: backup)
        }
        try FileManager.default.moveItem(at: logURL, to: backup)
        _ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
    }

    // MARK: - Index and files

    private func loadIndex() -> DebugLogIndex {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(DebugLogIndex.self, from: data) else {
            return DebugLogIndex()
        }
        return decoded
    }

    private func saveIndex(_ index: DebugLogIndex) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writeAtomically(try encoder.encode(index), to: indexURL)
    }

    private func writeAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temporary, options: .atomic)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    private func readOffset(_ url: URL) -> Int {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return 0 }
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private func readSeq(_ url: URL) -> Int {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return 0
        }
        if let number = object["nextSeq"] as? Int { return number }
        if let number = object["nextSeq"] as? NSNumber { return number.intValue }
        return 0
    }

    private func fileSize(_ url: URL) -> Int {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }

    private static func offsetURL(for session: DebugSession) -> URL {
        URL(fileURLWithPath: session.incomingPath).deletingLastPathComponent().appendingPathComponent("incoming.offset")
    }

    private static func metaURL(for session: DebugSession) -> URL {
        URL(fileURLWithPath: session.logPath).deletingLastPathComponent().appendingPathComponent("meta.json")
    }

    // MARK: - JSON

    static func events(from body: Data, maxEventBytes: Int) throws -> [[String: Any]] {
        let trimmed = body.trimmingWhitespace()
        if trimmed.isEmpty { throw DebugLogError.emptyBody }
        if trimmed.count > 1024 * 1024 { throw DebugLogError.bodyTooLarge }
        if let object = parseObject(trimmed) {
            if trimmed.count > maxEventBytes { throw DebugLogError.eventTooLarge }
            return [object]
        }
        var objects: [[String: Any]] = []
        var sawLine = false
        let text = String(decoding: trimmed, as: UTF8.self)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            sawLine = true
            guard let lineData = line.data(using: .utf8) else { throw DebugLogError.invalidJSON }
            if lineData.count > maxEventBytes { throw DebugLogError.eventTooLarge }
            guard let object = parseObject(lineData) else { throw DebugLogError.invalidJSON }
            objects.append(object)
        }
        if !sawLine || objects.isEmpty { throw DebugLogError.invalidJSON }
        return objects
    }

    static func parseObject(_ data: Data) -> [String: Any]? {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let object = value as? [String: Any] else {
            return nil
        }
        return object
    }

    static func encodeLine(_ object: [String: Any]) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return data + Data([0x0A])
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func uniqueID(now: Date, existing: Set<String>) -> String {
        let base = "s-\(clock(now))"
        if !existing.contains(base) { return base }
        for _ in 0..<8 {
            let suffix = String(format: "%04x", Int.random(in: 0...0xFFFF))
            let candidate = "\(base)-\(suffix)"
            if !existing.contains(candidate) { return candidate }
        }
        return "\(base)-\(UUID().uuidString.prefix(8))"
    }
}

private extension CharacterSet {
    static let sessionID = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
}

private extension Data {
    func trimmingWhitespace() -> Data {
        var bytes = [UInt8](self)
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        while let first = bytes.first, whitespace.contains(first) {
            bytes.removeFirst()
        }
        while let last = bytes.last, whitespace.contains(last) {
            bytes.removeLast()
        }
        return Data(bytes)
    }
}
