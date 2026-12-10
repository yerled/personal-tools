import XCTest
@testable import PersonalToolsCore

final class ToolSurfaceTests: XCTestCase {
    func testDoubleCommandOpensAndClosesThePanel() {
        var surface = ToolSurface()
        XCTAssertEqual(surface.doubleCommand(), .showPanel)
        XCTAssertEqual(surface.phase, .panel)
        XCTAssertEqual(surface.doubleCommand(), .hidePanel)
        XCTAssertEqual(surface.phase, .idle)
    }

    func testDoubleCommandDoesNotStartTheLoupe() {
        var surface = ToolSurface()
        XCTAssertEqual(surface.doubleCommand(), .showPanel)
        XCTAssertEqual(surface.phase, .panel)
        var idle = ToolSurface()
        XCTAssertNil(idle.activate(ToolIDs.eyedropper))
    }

    func testEyedropperRowStartsOnlyAfterThePanelIsOpen() {
        var surface = ToolSurface()
        _ = surface.doubleCommand()
        XCTAssertEqual(surface.activate(ToolIDs.eyedropper), .startLoupe)
        XCTAssertEqual(surface.phase, .panel)
        surface.userDismissedPanel()
        surface.noteLoupeBegan()
        XCTAssertEqual(surface.phase, .loupe)
        XCTAssertEqual(surface.doubleCommand(), .cancelLoupe)
        XCTAssertEqual(surface.phase, .idle)
    }

    func testEscapeClosesThePanelAndTheLoupe() {
        var surface = ToolSurface()
        XCTAssertNil(surface.escape())
        _ = surface.doubleCommand()
        XCTAssertEqual(surface.escape(), .hidePanel)
        surface.noteLoupeBegan()
        XCTAssertEqual(surface.escape(), .cancelLoupe)
        XCTAssertEqual(surface.phase, .idle)
    }

    func testScrollRowTogglesAndLogRowTogglesWithoutClosing() {
        var surface = ToolSurface()
        _ = surface.doubleCommand()
        XCTAssertEqual(surface.activate(ToolIDs.scrollFlip), .toggleScroll)
        XCTAssertEqual(surface.activate(ToolIDs.logService), .toggleLogService)
        XCTAssertEqual(surface.phase, .panel)
        XCTAssertEqual(surface.logAction(.newLogSession), .newLogSession)
        XCTAssertEqual(surface.logAction(.clearLogSession), .clearLogSession)
        XCTAssertEqual(surface.logAction(.copyLogInstructions), .copyLogInstructions)
        XCTAssertNil(surface.logAction(.toggleScroll))
    }

    func testMenuOpensThePanelAndReplacesTheLoupe() {
        var surface = ToolSurface()
        XCTAssertEqual(surface.openFromMenu(), .showPanel)
        surface.noteLoupeBegan()
        XCTAssertEqual(surface.openFromMenu(), .replaceLoupeWithPanel)
        XCTAssertEqual(surface.phase, .panel)
    }

    func testRegistryListsTheThreeToolsAndAppendsARegistration() {
        var registry = ToolPanelRegistry()
        registry.register(ToolPanelItem(
            id: "notes",
            title: "笔记",
            status: "空",
            isToggle: false,
            isOn: false
        ))
        let items = registry.items(scrollOn: true, eyedropperEnabled: true, logRunning: false, logStatus: "已停止")
        XCTAssertEqual(items.map(\.id), [ToolIDs.scrollFlip, ToolIDs.eyedropper, ToolIDs.logService, "notes"])
        XCTAssertTrue(items[0].isToggle)
        XCTAssertTrue(items[0].isOn)
        XCTAssertFalse(items[1].isToggle)
        XCTAssertEqual(items[1].title, "取色器")
        XCTAssertEqual(items[2].title, "日志服务")
        XCTAssertFalse(items[2].isOn)
    }

    func testWebToolsFollowTheNativeRowsAndDoNotStartTheLoupe() {
        var registry = ToolPanelRegistry()
        registry.registerWebTool(WebToolRegistration(
            id: "web-json",
            title: "JSON 格式化",
            relativePath: "tools/json-format/index.html"
        ))
        let items = registry.items(scrollOn: true, eyedropperEnabled: true, logRunning: false, logStatus: "已停止")
        XCTAssertEqual(items.map(\.id), [ToolIDs.scrollFlip, ToolIDs.eyedropper, ToolIDs.logService, "web-json"])
        XCTAssertTrue(items.allSatisfy { $0.section.isEmpty })
        XCTAssertEqual(items[3].title, "JSON 格式化")
        XCTAssertEqual(items[3].status, WebToolCatalog.openStatus)
        XCTAssertFalse(items[3].isToggle)
        var surface = ToolSurface()
        _ = surface.doubleCommand()
        XCTAssertNil(surface.activate("web-json"))
        XCTAssertEqual(surface.phase, .panel)
    }

    func testRegisteringABuiltInIdDoesNotDuplicateTheRow() {
        var registry = ToolPanelRegistry()
        registry.register(ToolPanelItem(id: ToolIDs.scrollFlip, title: "别的", status: "", isToggle: false, isOn: false))
        let items = registry.items(scrollOn: false, eyedropperEnabled: false, logRunning: false, logStatus: "已停止")
        XCTAssertEqual(items.filter { $0.id == ToolIDs.scrollFlip }.count, 1)
        XCTAssertEqual(items.count, 3)
    }
}
