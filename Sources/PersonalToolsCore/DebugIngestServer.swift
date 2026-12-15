import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum DebugServerError: Error, Equatable {
    case portInUse(UInt16)
    case bindFailed(Int32)

    public var chineseMessage: String {
        switch self {
        case let .portInUse(port):
            return "日志服务没有启动：端口 \(port) 已被占用。请关掉占用这个端口的程序后再打开日志服务。服务只监听 127.0.0.1，不会对局域网开放。"
        case let .bindFailed(code):
            return "日志服务没有启动（系统错误 \(code)）。服务只监听 127.0.0.1，不会对局域网开放。"
        }
    }
}

/// Local ingest server. The accept loop blocks in `poll` and also drains
/// `incoming.ndjson`. It is not running unless the user left the service on.
public final class DebugIngestServer {
    public let store: DebugLogStore
    public private(set) var boundHost: String = ""
    public private(set) var boundPort: UInt16 = 0
    public private(set) var isRunning = false

    private var listenFD: Int32 = -1
    private var wakeRead: Int32 = -1
    private var wakeWrite: Int32 = -1
    private var thread: Thread?
    private let state = NSLock()
    private var stopRequested = false
    private let stopped = DispatchSemaphore(value: 0)

    public init(store: DebugLogStore) {
        self.store = store
    }

    @discardableResult
    public func start(port: UInt16 = DebugLogLocation.defaultPort) throws -> UInt16 {
        state.lock()
        if isRunning {
            let existing = boundPort
            state.unlock()
            return existing
        }
        state.unlock()

        let fd = try Self.bindLoopback(port)
        var pipeFDs = [Int32](repeating: -1, count: 2)
        guard pipe(&pipeFDs) == 0 else {
            SystemSocket.close(fd)
            throw DebugServerError.bindFailed(errno)
        }
        let resolved = try Self.port(of: fd)
        state.lock()
        listenFD = fd
        wakeRead = pipeFDs[0]
        wakeWrite = pipeFDs[1]
        boundHost = "127.0.0.1"
        boundPort = resolved
        stopRequested = false
        isRunning = true
        state.unlock()

        let thread = Thread { [weak self] in
            self?.loop()
            self?.stopped.signal()
        }
        thread.name = "com.yerled.personaltools.log-ingest"
        self.thread = thread
        thread.start()
        return resolved
    }

    public func stop() {
        state.lock()
        let running = isRunning
        if running {
            stopRequested = true
            let wake = wakeWrite
            if wake >= 0 {
                var byte: UInt8 = 1
                _ = SystemSocket.write(wake, &byte, 1)
            }
        }
        state.unlock()
        guard running else { return }
        stopped.wait()
        thread = nil
    }

    /// Test hook and the poll loop both use this. Complete incoming lines are
    /// merged; a partial trailing line stays in the file.
    @discardableResult
    public func drainNow() throws -> Int {
        try store.drainAllIncoming()
    }

    private func loop() {
        while !isStopRequested() {
            let listen = listenFD
            let wake = wakeRead
            var fds = [pollfd(), pollfd()]
            fds[0].fd = listen
            fds[0].events = Int16(POLLIN)
            fds[1].fd = wake
            fds[1].events = Int16(POLLIN)
            _ = poll(&fds, nfds_t(2), 250)
            if isStopRequested() { break }
            _ = try? drainNow()
            if fds[0].revents & Int16(POLLIN) != 0 {
                acceptReady(listen)
            }
        }
        closeSockets()
    }

    private func acceptReady(_ listen: Int32) {
        while !isStopRequested() {
            let client = accept(listen, nil, nil)
            if client < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                break
            }
            handle(client)
            SystemSocket.close(client)
        }
    }

    private func handle(_ client: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var request: DebugHTTPRequest?
        while buffer.count < DebugHTTP.maxBodyBytes + 16 * 1024 {
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return SystemSocket.read(client, base, raw.count)
            }
            if count == 0 { break }
            if count < 0 { break }
            buffer.append(contentsOf: chunk.prefix(count))
            switch DebugHTTP.parse(buffer) {
            case .incomplete:
                continue
            case .invalid:
                request = nil
                buffer.removeAll()
                break
            case let .ready(parsed):
                request = parsed
                break
            }
            if request != nil || buffer.isEmpty { break }
        }
        let response: DebugHTTPResponse
        if let request {
            response = DebugHTTP.handle(request, store: store)
        } else {
            response = DebugHTTPResponse(
                status: 400,
                headers: [
                    ("Access-Control-Allow-Origin", "*"),
                    ("Content-Length", "0"),
                    ("Connection", "close")
                ],
                body: Data()
            )
        }
        let bytes = response.serialized()
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let wrote = SystemSocket.write(client, base.advanced(by: sent), raw.count - sent)
                if wrote <= 0 { break }
                sent += wrote
            }
        }
    }

    private func isStopRequested() -> Bool {
        state.lock()
        defer { state.unlock() }
        return stopRequested
    }

    private func closeSockets() {
        state.lock()
        let listen = listenFD
        let readFD = wakeRead
        let writeFD = wakeWrite
        listenFD = -1
        wakeRead = -1
        wakeWrite = -1
        isRunning = false
        state.unlock()
        if listen >= 0 { SystemSocket.close(listen) }
        if readFD >= 0 { SystemSocket.close(readFD) }
        if writeFD >= 0 { SystemSocket.close(writeFD) }
    }

    private static func bindLoopback(_ port: UInt16) throws -> Int32 {
        let fd = SystemSocket.stream()
        if fd < 0 { throw DebugServerError.bindFailed(errno) }
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = in_addr_t(UInt32(INADDR_LOOPBACK).bigEndian)
        let bound = withUnsafePointer(to: &address) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                bind(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bound != 0 {
            let code = errno
            SystemSocket.close(fd)
            if code == EADDRINUSE { throw DebugServerError.portInUse(port) }
            throw DebugServerError.bindFailed(code)
        }
        if listen(fd, 32) != 0 {
            let code = errno
            SystemSocket.close(fd)
            throw DebugServerError.bindFailed(code)
        }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        return fd
    }

    private static func port(of fd: Int32) throws -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                getsockname(fd, socketAddress, &length)
            }
        }
        if result != 0 { throw DebugServerError.bindFailed(errno) }
        return UInt16(bigEndian: address.sin_port)
    }
}

enum SystemSocket {
    static func stream() -> Int32 {
        #if canImport(Glibc)
        return socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        return socket(AF_INET, SOCK_STREAM, 0)
        #endif
    }

    static func close(_ fd: Int32) {
        #if canImport(Glibc)
        _ = Glibc.close(fd)
        #else
        _ = Darwin.close(fd)
        #endif
    }

    static func read(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Glibc)
        return Glibc.read(fd, UnsafeMutableRawPointer(mutating: buffer), count)
        #else
        return Darwin.read(fd, UnsafeMutableRawPointer(mutating: buffer), count)
        #endif
    }

    static func write(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Glibc)
        return Glibc.write(fd, buffer, count)
        #else
        return Darwin.write(fd, buffer, count)
        #endif
    }
}
