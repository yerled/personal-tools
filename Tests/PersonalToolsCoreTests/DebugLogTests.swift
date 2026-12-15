import XCTest
@testable import PersonalToolsCore

final class DebugLogTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("personal-tools-logs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRootAndPortAreTheAgreedValues() {
        XCTAssertEqual(DebugLogLocation.defaultRootPath, "/Users/yuanguanglong/Documents/grok/debug-logs")
        XCTAssertEqual(DebugLogLocation.defaultPort, 9473)
        XCTAssertNotEqual(DebugLogLocation.defaultPort, 7242)
        XCTAssertNotEqual(DebugLogLocation.defaultPort, 7772)
    }

    func testIngestWritesCursorFieldsAndKeepsClientFields() throws {
        let store = try DebugLogStore(root: root)
        let body = Data("""
        {"hypothesisId":"H1","location":"App.swift:10","message":"checkpoint","data":{"n":1},"timestamp":1730000000000}
        """.utf8)
        XCTAssertEqual(try store.ingest(sessionID: "alpha", body: body), 1)
        let lines = try store.readLines(sessionID: "alpha")
        XCTAssertEqual(lines.count, 1)
        let object = try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any]
        XCTAssertEqual(object?["hypothesisId"] as? String, "H1")
        XCTAssertEqual(object?["location"] as? String, "App.swift:10")
        XCTAssertEqual(object?["message"] as? String, "checkpoint")
        XCTAssertEqual(object?["seq"] as? Int, 1)
        XCTAssertNotNil(object?["receivedAt"] as? String)
        let index = store.index()
        XCTAssertEqual(index.sessions.count, 1)
        XCTAssertEqual(index.sessions[0].id, "alpha")
        XCTAssertEqual(index.sessions[0].logPath, index.sessions[0].logPath)
        XCTAssertTrue(index.sessions[0].logPath.hasSuffix("/alpha/log.ndjson"))
        XCTAssertTrue(index.sessions[0].incomingPath.hasSuffix("/alpha/incoming.ndjson"))
        XCTAssertFalse(index.sessions[0].createdAt.isEmpty)
        XCTAssertFalse(index.sessions[0].name.isEmpty)
        let indexFile = try Data(contentsOf: root.appendingPathComponent("sessions.json"))
        let saved = try JSONDecoder().decode(DebugLogIndex.self, from: indexFile)
        XCTAssertEqual(saved.sessions[0].id, "alpha")
    }

    func testNDJSONAndFilters() throws {
        let store = try DebugLogStore(root: root)
        let body = Data("""
        {"hypothesisId":"H1","message":"one","data":{"keep":true}}
        {"hypothesisId":"H2","message":"two"}
        """.utf8)
        XCTAssertEqual(try store.ingest(sessionID: "s1", body: body), 2)
        XCTAssertEqual(try store.readLines(sessionID: "s1", hypothesisID: "H2").count, 1)
        XCTAssertEqual(try store.readLines(sessionID: "s1", query: "one").count, 1)
        XCTAssertEqual(try store.readLines(sessionID: "s1", query: "ONE", hypothesisID: "H1").count, 1)
        XCTAssertTrue(try store.readLines(sessionID: "s1", query: "one", hypothesisID: "H2").isEmpty)
    }

    func testIncomingKeepsAPartialLineThenMergesTheFinishedOne() throws {
        let store = try DebugLogStore(root: root)
        let session = try store.createSession(id: "file-session")
        let url = URL(fileURLWithPath: session.incomingPath)
        try Data("{\"hypothesisId\":\"H9\",\"message\":\"partial\"".utf8).write(to: url)
        XCTAssertEqual(try store.drainIncoming(sessionID: session.id), 0)
        XCTAssertTrue(try store.readLines(sessionID: session.id).isEmpty)
        let handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data("}\n{\"message\":\"next\"".utf8))
        handle.closeFile()
        XCTAssertEqual(try store.drainIncoming(sessionID: session.id), 1)
        let lines = try store.readLines(sessionID: session.id)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("H9"))
        XCTAssertFalse(lines[0].contains("next"))
        XCTAssertEqual(try store.drainIncoming(sessionID: session.id), 0)
        let leftover = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(leftover, "{\"message\":\"next\"")
    }

    func testClearKeepsTheSessionAndDropsTheLines() throws {
        let store = try DebugLogStore(root: root)
        _ = try store.ingest(sessionID: "keep", body: Data("{\"message\":\"x\"}".utf8))
        try store.clear(sessionID: "keep")
        XCTAssertTrue(try store.readLines(sessionID: "keep").isEmpty)
        XCTAssertEqual(store.index().sessions.map(\.id), ["keep"])
    }

    func testRotationMovesTheFullLogAside() throws {
        let store = try DebugLogStore(root: root, maxEventBytes: 64 * 1024, maxSessionBytes: 80)
        let body = Data("{\"message\":\"0123456789abcdef\"}".utf8)
        _ = try store.ingest(sessionID: "rot", body: body)
        _ = try store.ingest(sessionID: "rot", body: body)
        _ = try store.ingest(sessionID: "rot", body: body)
        let session = try XCTUnwrap(store.index().sessions.first)
        XCTAssertNotNil(store.rotatedLogPath(for: session))
        let current = try String(contentsOfFile: session.logPath, encoding: .utf8)
        XCTAssertFalse(current.isEmpty)
        XCTAssertLessThan(current.utf8.count, 80 * 3)
    }

    func testOversizedEventIsRejected() throws {
        let store = try DebugLogStore(root: root, maxEventBytes: 32, maxSessionBytes: 1024)
        let body = Data("{\"message\":\"this line is definitely too long\"}".utf8)
        XCTAssertThrowsError(try store.ingest(sessionID: "big", body: body)) { error in
            XCTAssertEqual(error as? DebugLogError, .eventTooLarge)
        }
    }

    func testRejectsPathTraversalSessionIDs() {
        XCTAssertFalse(DebugLogStore.isValidSessionID("../etc"))
        XCTAssertFalse(DebugLogStore.isValidSessionID("a/b"))
        XCTAssertFalse(DebugLogStore.isValidSessionID(""))
        XCTAssertTrue(DebugLogStore.isValidSessionID("s-20261210-091900"))
    }
}
