import AppKit
import PersonalToolsCore

/// In-process debug log service. The listen socket exists only while the
/// saved switch is on. Incoming files are drained on the server thread.
final class LogServiceController: NSObject {
    private let preferencesController: PreferencesController
    private var store: DebugLogStore?
    private var server: DebugIngestServer?
    private var lastError: String?
    private let statusItem = NSMenuItem()
    private let toggleItem = NSMenuItem()
    private weak var menu: NSMenu?

    var onChange: (() -> Void)?

    init(preferences: PreferencesController) {
        preferencesController = preferences
        super.init()
        statusItem.isEnabled = false
        toggleItem.target = self
        toggleItem.action = #selector(toggleFromMenu)
    }

    var isRunning: Bool { server?.isRunning == true }

    /// Retry a saved "on" switch that failed, for example because the port was busy.
    var wantsPeriodicRefresh: Bool {
        preferencesController.preferences.logServiceEnabled && !isRunning
    }

    func install(into menu: NSMenu) {
        self.menu = menu
        let section = NSMenuItem(title: ChineseCopy.logSection, action: nil, keyEquivalent: "")
        section.isEnabled = false
        menu.addItem(section)
        menu.addItem(statusItem)
        menu.addItem(toggleItem)
        refreshMenu()
    }

    func apply(enabled: Bool) {
        if enabled {
            if !isRunning {
                start()
            }
        } else {
            stop()
        }
        refreshMenu()
        onChange?()
    }

    func periodicRefresh() {
        guard wantsPeriodicRefresh else { return }
        start()
        refreshMenu()
        onChange?()
    }

    func shutdown() {
        stop()
    }

    func statusLine() -> String {
        if isRunning {
            let session = store?.currentSession()?.id ?? ""
            return "运行中 · 127.0.0.1:\(DebugLogLocation.defaultPort) · \(session)"
        }
        if let lastError {
            return lastError
        }
        return "已停止"
    }

    func newSession() -> String {
        guard let store = openStore() else { return lastError ?? ChineseCopy.logDirectoryFailed }
        do {
            let session = try store.createSession()
            lastError = nil
            onChange?()
            return "已新建会话 \(session.id)"
        } catch {
            return "新建会话失败"
        }
    }

    func clearCurrent() -> String {
        guard let store = openStore() else { return lastError ?? ChineseCopy.logDirectoryFailed }
        guard let session = store.currentSession() else { return "还没有会话" }
        do {
            try store.clear(sessionID: session.id)
            onChange?()
            return "已清空 \(session.id)"
        } catch {
            return "清空会话失败"
        }
    }

    func instructions() -> String? {
        guard let store = openStore() else { return nil }
        let session: DebugSession
        if let current = store.currentSession() {
            session = current
        } else if let created = try? store.createSession() {
            session = created
        } else {
            return nil
        }
        return LogHandoff.text(
            session: session,
            port: DebugLogLocation.defaultPort,
            serviceRunning: isRunning
        )
    }

    private func start() {
        guard let store = openStore() else { return }
        if server == nil {
            server = DebugIngestServer(store: store)
        }
        do {
            _ = try server?.start(port: DebugLogLocation.defaultPort)
            if store.currentSession() == nil {
                _ = try store.createSession()
            }
            lastError = nil
        } catch let error as DebugServerError {
            lastError = error.chineseMessage
        } catch {
            lastError = DebugServerError.bindFailed(0).chineseMessage
        }
    }

    private func stop() {
        server?.stop()
        server = nil
        if !preferencesController.preferences.logServiceEnabled {
            lastError = nil
        }
    }

    private func openStore() -> DebugLogStore? {
        if let store { return store }
        do {
            let opened = try DebugLogStore(root: DebugLogLocation.defaultRoot)
            store = opened
            return opened
        } catch {
            lastError = ChineseCopy.logDirectoryFailed
            return nil
        }
    }

    private func refreshMenu() {
        if isRunning {
            statusItem.title = "运行中 · 127.0.0.1:\(DebugLogLocation.defaultPort)"
            toggleItem.title = ChineseCopy.logStop
            toggleItem.state = .on
        } else if lastError != nil {
            statusItem.title = ChineseCopy.logStartFailed
            toggleItem.title = ChineseCopy.logStart
            toggleItem.state = .off
        } else {
            statusItem.title = ChineseCopy.logStopped
            toggleItem.title = ChineseCopy.logStart
            toggleItem.state = .off
        }
    }

    @objc private func toggleFromMenu() {
        preferencesController.update { $0.logServiceEnabled.toggle() }
    }
}
