import XCTest
@testable import PersonalToolsCore

final class LogCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("personal-tools-cli-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testListShowFilterAndClear() throws {
        let store = try DebugLogStore(root: root)
        _ = try store.ingest(sessionID: "box", body: Data("{\"hypothesisId\":\"H1\",\"message\":\"needle\"}\n{\"hypothesisId\":\"H2\",\"message\":\"other\"}".utf8))
        let list = LogCLI.invoke(arguments: ["log", "list"], root: root)
        XCTAssertEqual(list.status, 0)
        XCTAssertTrue(list.stdout.contains("box"))
        XCTAssertTrue(list.stdout.contains("log.ndjson"))
        XCTAssertTrue(list.stdout.contains("incoming.ndjson"))

        let shown = LogCLI.invoke(arguments: ["show", "box", "--hypothesis", "H1"], root: root)
        XCTAssertEqual(shown.status, 0)
        XCTAssertTrue(shown.stdout.contains("needle"))
        XCTAssertFalse(shown.stdout.contains("other"))

        let queried = LogCLI.invoke(arguments: ["log", "show", "box", "--query", "other"], root: root)
        XCTAssertTrue(queried.stdout.contains("H2"))
        XCTAssertFalse(queried.stdout.contains("needle"))

        let cleared = LogCLI.invoke(arguments: ["log", "clear", "box"], root: root)
        XCTAssertEqual(cleared.status, 0)
        XCTAssertTrue(cleared.stdout.contains("CLEARED\tbox"))
        XCTAssertEqual(try DebugLogStore(root: root).readLines(sessionID: "box").count, 0)
        XCTAssertEqual(LogCLI.invoke(arguments: ["log", "show", "missing"], root: root).status, 1)
    }

    func testHandoffNamesTheURLTheFilesAndTheReadCommand() throws {
        let store = try DebugLogStore(root: root)
        let session = try store.createSession(id: "handoff")
        let text = LogHandoff.text(session: session, port: DebugLogLocation.defaultPort, serviceRunning: true)
        XCTAssertTrue(text.contains("http://127.0.0.1:9473/ingest/handoff"))
        XCTAssertTrue(text.contains(session.logPath))
        XCTAssertTrue(text.contains(session.incomingPath))
        XCTAssertTrue(text.contains("hypothesisId"))
        XCTAssertTrue(text.contains("log show handoff"))
        XCTAssertTrue(text.contains("--hypothesis H1"))
        XCTAssertFalse(text.contains("7242"))
        XCTAssertFalse(text.contains("7772"))
        XCTAssertTrue(text.contains("127.0.0.1"))
    }
}
