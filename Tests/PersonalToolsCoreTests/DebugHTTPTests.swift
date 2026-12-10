import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import PersonalToolsCore

final class DebugHTTPTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("personal-tools-http-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testPreflightAllowsDebugHeaders() throws {
        let store = try DebugLogStore(root: root)
        let raw = Data(
            "OPTIONS /ingest/alpha HTTP/1.1\r\nHost: 127.0.0.1:9473\r\nOrigin: http://localhost:3000\r\nAccess-Control-Request-Method: POST\r\nAccess-Control-Request-Headers: content-type,x-debug-session-id\r\n\r\n".utf8
        )
        guard case let .ready(request) = DebugHTTP.parse(raw) else {
            return XCTFail("expected a complete preflight")
        }
        let response = DebugHTTP.handle(request, store: store)
        XCTAssertEqual(response.status, 204)
        let headers = Dictionary(uniqueKeysWithValues: response.headers.map { ($0.0.lowercased(), $0.1) })
        XCTAssertEqual(headers["access-control-allow-origin"], "*")
        XCTAssertEqual(headers["access-control-allow-methods"], "POST, OPTIONS")
        XCTAssertTrue(headers["access-control-allow-headers"]?.contains("content-type") == true)
        XCTAssertTrue(headers["access-control-allow-headers"]?.contains("x-debug-session-id") == true)
        XCTAssertEqual(headers["access-control-allow-private-network"], "true")
    }

    func testJSONAndNDJSONPostsRoundTripThroughTheParser() throws {
        let store = try DebugLogStore(root: root)
        let json = "{\"hypothesisId\":\"H1\",\"message\":\"from-http\"}"
        let request = makeRequest(method: "POST", path: "/ingest/alpha", body: Data(json.utf8), type: "application/json")
        let response = DebugHTTP.handle(request, store: store)
        XCTAssertEqual(response.status, 200)
        let ndjson = "{\"hypothesisId\":\"H2\",\"message\":\"line\"}\n{\"message\":\"second\"}\n"
        let second = makeRequest(method: "POST", path: "/ingest/alpha", body: Data(ndjson.utf8), type: "application/x-ndjson")
        XCTAssertEqual(DebugHTTP.handle(second, store: store).status, 200)
        XCTAssertEqual(try store.readLines(sessionID: "alpha").count, 3)
        XCTAssertEqual(DebugHTTP.handle(makeRequest(method: "GET", path: "/ingest/alpha", body: Data(), type: "text/plain"), store: store).status, 404)
        XCTAssertEqual(DebugHTTP.sessionID(from: "/ingest/../secret"), nil)
    }

    func testServerBindsLoopbackAndAcceptsAPost() throws {
        let store = try DebugLogStore(root: root)
        let server = DebugIngestServer(store: store)
        let port = try server.start(port: 0)
        defer { server.stop() }
        XCTAssertEqual(server.boundHost, "127.0.0.1")
        XCTAssertNotEqual(port, 0)
        let body = "{\"hypothesisId\":\"H1\",\"location\":\"t.swift:1\",\"message\":\"live\",\"data\":{\"ok\":true},\"timestamp\":1}"
        let response = try send(port: port, method: "POST", path: "/ingest/live", body: body)
        XCTAssertTrue(response.contains("200"))
        XCTAssertTrue(response.contains("\"ok\":true") || response.contains("\"accepted\":1"))
        let lines = try store.readLines(sessionID: "live")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("\"seq\":1"))
        XCTAssertTrue(lines[0].contains("receivedAt"))

        let blocked = DebugIngestServer(store: store)
        XCTAssertThrowsError(try blocked.start(port: port)) { error in
            guard case DebugServerError.portInUse = error else {
                return XCTFail("expected port in use, got \(error)")
            }
        }
        XCTAssertTrue(DebugServerError.portInUse(port).chineseMessage.contains("已被占用"))
        XCTAssertTrue(DebugServerError.portInUse(port).chineseMessage.contains("127.0.0.1"))
    }

    func testServerMergesAFinishedIncomingLine() throws {
        let store = try DebugLogStore(root: root)
        let session = try store.createSession(id: "tail")
        let server = DebugIngestServer(store: store)
        _ = try server.start(port: 0)
        defer { server.stop() }
        try Data("{\"message\":\"waiting\"}".utf8).write(to: URL(fileURLWithPath: session.incomingPath))
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertTrue(try store.readLines(sessionID: "tail").isEmpty)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: session.incomingPath))
        handle.seekToEndOfFile()
        handle.write(Data("\n".utf8))
        handle.closeFile()
        let deadline = Date().addingTimeInterval(2)
        var merged = false
        while Date() < deadline {
            if try store.readLines(sessionID: "tail").count == 1 {
                merged = true
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(merged)
    }

    private func makeRequest(method: String, path: String, body: Data, type: String) -> DebugHTTPRequest {
        var headers = ["content-type": type]
        if method == "POST" {
            headers["content-length"] = String(body.count)
        }
        return DebugHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func send(port: UInt16, method: String, path: String, body: String) throws -> String {
        let fd = SystemSocket.stream()
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { SystemSocket.close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = in_addr_t(UInt32(INADDR_LOOPBACK).bigEndian)
        let connected = withUnsafePointer(to: &address) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(connected, 0)
        let payload = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        _ = payload.withCString { bytes in
            SystemSocket.write(fd, bytes, strlen(bytes))
        }
        var collected = Data()
        var chunk = [UInt8](repeating: 0, count: 2048)
        while true {
            let count = chunk.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return SystemSocket.read(fd, base, raw.count)
            }
            if count <= 0 { break }
            collected.append(contentsOf: chunk.prefix(count))
        }
        return String(decoding: collected, as: UTF8.self)
    }
}
