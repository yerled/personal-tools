import Foundation

/// Stable ids for the built-in panel rows. Extra tools use their own ids.
public enum ToolIDs {
    public static let scrollFlip = "scroll-flip"
    public static let eyedropper = "eyedropper"
    public static let logService = "log-service"
}

/// One row in the Command-double-tap panel.
public struct ToolPanelItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var status: String
    /// A toggle row shows its on/off state. A run row performs an action.
    public var isToggle: Bool
    public var isOn: Bool
    /// Empty for the built-in rows. Web tools share one section title so the panel can label the group.
    public var section: String

    public init(id: String, title: String, status: String, isToggle: Bool, isOn: Bool, section: String = "") {
        self.id = id
        self.title = title
        self.status = status
        self.isToggle = isToggle
        self.isOn = isOn
        self.section = section
    }
}

/// Built-in tools plus anything registered later. The panel renders this list,
/// so a new registration shows up as another row without a panel rewrite.
public struct ToolPanelRegistry: Equatable, Sendable {
    public private(set) var extras: [ToolPanelItem]
    public private(set) var webTools: [WebToolRegistration]

    public init(extras: [ToolPanelItem] = [], webTools: [WebToolRegistration] = []) {
        self.extras = extras
        self.webTools = webTools
    }

    public mutating func register(_ item: ToolPanelItem) {
        extras.removeAll { $0.id == item.id }
        extras.append(item)
    }

    public mutating func registerWebTool(_ tool: WebToolRegistration) {
        webTools.removeAll { $0.id == tool.id }
        webTools.append(tool)
    }

    public func items(
        scrollOn: Bool,
        eyedropperEnabled: Bool,
        logRunning: Bool,
        logStatus: String
    ) -> [ToolPanelItem] {
        let builtIn = [
            ToolPanelItem(
                id: ToolIDs.scrollFlip,
                title: "鼠标滚轮反向",
                status: scrollOn ? "已开启 · 只反转鼠标滚轮，触控板不变" : "已关闭",
                isToggle: true,
                isOn: scrollOn
            ),
            ToolPanelItem(
                id: ToolIDs.eyedropper,
                title: "取色器",
                status: eyedropperEnabled ? "点击进入放大镜" : "已关闭 · 点击将启用并进入放大镜",
                isToggle: false,
                isOn: false
            ),
            ToolPanelItem(
                id: ToolIDs.logService,
                title: "日志服务",
                status: logStatus,
                isToggle: true,
                isOn: logRunning
            )
        ]
        let known = Set(builtIn.map(\.id))
        let webRows = webTools.filter { !known.contains($0.id) }.map { tool in
            ToolPanelItem(
                id: tool.id,
                title: tool.title,
                status: WebToolCatalog.openStatus,
                isToggle: false,
                isOn: false,
                section: WebToolCatalog.sectionTitle
            )
        }
        return builtIn + extras.filter { !known.contains($0.id) } + webRows
    }
}

public enum ToolSurfacePhase: Equatable, Sendable {
    case idle
    case panel
    case loupe
}

public enum ToolSurfaceEffect: Equatable, Sendable {
    case showPanel
    case hidePanel
    case cancelLoupe
    case startLoupe
    case toggleScroll
    case toggleLogService
    case newLogSession
    case clearLogSession
    case copyLogInstructions
    /// The loupe was up. Close it and show the panel.
    case replaceLoupeWithPanel
}

/// What a double Command tap, Escape, and a panel row do.
///
/// The double-tap recognizer itself is unchanged. This type only decides
/// where a recognized tap goes: open the panel, close the panel, or leave
/// the loupe. It never starts the eyedropper.
public struct ToolSurface: Equatable, Sendable {
    public private(set) var phase: ToolSurfacePhase

    public init(phase: ToolSurfacePhase = .idle) {
        self.phase = phase
    }

    public mutating func doubleCommand() -> ToolSurfaceEffect {
        switch phase {
        case .loupe:
            phase = .idle
            return .cancelLoupe
        case .panel:
            phase = .idle
            return .hidePanel
        case .idle:
            phase = .panel
            return .showPanel
        }
    }

    /// Escape closes the panel, or the loupe when the loupe is up.
    /// Returns nil when nothing of ours is open, so the key is not swallowed.
    public mutating func escape() -> ToolSurfaceEffect? {
        switch phase {
        case .loupe:
            phase = .idle
            return .cancelLoupe
        case .panel:
            phase = .idle
            return .hidePanel
        case .idle:
            return nil
        }
    }

    public mutating func openFromMenu() -> ToolSurfaceEffect {
        switch phase {
        case .loupe:
            phase = .panel
            return .replaceLoupeWithPanel
        case .panel, .idle:
            phase = .panel
            return .showPanel
        }
    }

    public mutating func userDismissedPanel() {
        if phase == .panel {
            phase = .idle
        }
    }

    /// The loupe is on screen. Double-tap and Escape cancel it instead of opening the panel.
    public mutating func noteLoupeBegan() {
        phase = .loupe
    }

    /// The loupe closed on its own (click, capture failure, or a second cancel).
    public mutating func noteLoupeEnded() {
        if phase == .loupe {
            phase = .idle
        }
    }

    public mutating func activate(_ toolID: String) -> ToolSurfaceEffect? {
        guard phase == .panel else { return nil }
        switch toolID {
        case ToolIDs.scrollFlip:
            return .toggleScroll
        case ToolIDs.eyedropper:
            // Stay on the panel phase until the loupe is actually on screen.
            // A missing screen-recording permission must not leave us stuck.
            return .startLoupe
        case ToolIDs.logService:
            return .toggleLogService
        default:
            return nil
        }
    }

    public mutating func logAction(_ effect: ToolSurfaceEffect) -> ToolSurfaceEffect? {
        guard phase == .panel else { return nil }
        switch effect {
        case .newLogSession, .clearLogSession, .copyLogInstructions:
            return effect
        default:
            return nil
        }
    }
}
