import XCTest
@testable import PersonalToolsCore

final class WebToolCatalogTests: XCTestCase {
    private let panelRows: [(id: String, title: String, path: String)] = [
        ("web-json", "JSON 格式化", "tools/json-format/index.html"),
        ("web-text-diff", "文本 Diff", "tools/text-diff.html"),
        ("web-qr", "二维码", "tools/qr-code.html"),
        ("web-timestamp", "时间戳", "tools/timestamp/index.html"),
        ("web-image-compress", "图片压缩", "tools/image-compress.html"),
        ("web-image-crop", "图片裁剪", "tools/image-cropper.html"),
        ("web-image-graffiti", "图片涂鸦", "tools/image-graffiti.html"),
        ("web-map-align", "地图对齐", "tools/map-aligner.html"),
        ("web-seo", "SEO 结构", "tools/seo-inspect.html")
    ]

    func testCatalogRejectsPathsThatLeaveTheWebRoot() {
        XCTAssertFalse(WebToolCatalog.isSafeRelativePath("../secret"))
        XCTAssertFalse(WebToolCatalog.isSafeRelativePath("/etc/passwd"))
        XCTAssertFalse(WebToolCatalog.isSafeRelativePath("tools/../../outside.html"))
        XCTAssertFalse(WebToolCatalog.isSafeRelativePath("tools//index.html"))
        XCTAssertNil(WebToolCatalog.fileURL(root: URL(fileURLWithPath: "/tmp/web"), relativePath: "../secret"))
        let text = """
        # comment
        web-json\tJSON 格式化\ttools/json-format/index.html
        bad\tNope\t../secret
        web-json\t重复\ttools/text-diff.html
        """
        let parsed = WebToolCatalog.parse(text)
        XCTAssertEqual(parsed.map(\.id), ["web-json"])
        XCTAssertEqual(parsed.first?.relativePath, "tools/json-format/index.html")
    }

    func testShippedCatalogListsNinePeerToolsAndNotTheHomePage() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let webRoot = root.appendingPathComponent("WebTools")
        let catalogURL = webRoot.appendingPathComponent("catalog.txt")
        let text = try String(contentsOf: catalogURL, encoding: .utf8)
        let parsed = WebToolCatalog.parse(text)
        XCTAssertEqual(parsed.map(\.id), panelRows.map(\.id))
        XCTAssertEqual(parsed.map(\.title), panelRows.map(\.title))
        XCTAssertEqual(parsed.map(\.relativePath), panelRows.map(\.path))
        XCTAssertFalse(parsed.contains { $0.relativePath == "index.html" })
        var registry = ToolPanelRegistry()
        for tool in parsed {
            registry.registerWebTool(tool)
        }
        let items = registry.items(scrollOn: true, eyedropperEnabled: true, logRunning: false, logStatus: "已停止")
        XCTAssertEqual(
            items.map(\.id),
            [ToolIDs.scrollFlip, ToolIDs.eyedropper, ToolIDs.logService] + parsed.map(\.id)
        )
        XCTAssertTrue(items.allSatisfy { $0.section.isEmpty })
        let manager = FileManager.default
        let home = webRoot.appendingPathComponent("index.html")
        XCTAssertTrue(manager.fileExists(atPath: home.path))
        for tool in parsed {
            let page = try XCTUnwrap(WebToolCatalog.fileURL(root: webRoot, relativePath: tool.relativePath))
            XCTAssertTrue(manager.fileExists(atPath: page.path), tool.relativePath)
        }
        for notice in ["tools/json-format/NOTICE.txt", "tools/timestamp/NOTICE.txt"] {
            let url = try XCTUnwrap(WebToolCatalog.fileURL(root: webRoot, relativePath: notice))
            let body = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(body.contains("FeHelper"))
        }
        let evalCore = webRoot.appendingPathComponent("tools/static/vendor/evalCore.min.js")
        let size = try manager.attributesOfItem(atPath: evalCore.path)[.size] as? NSNumber
        XCTAssertGreaterThan(size?.intValue ?? 0, 1_000_000)
    }
}
