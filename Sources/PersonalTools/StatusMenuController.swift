import AppKit
import PersonalToolsCore

/// Menu-bar owner. Tools add their own items. A 1 Hz timer runs only while a
/// feature still needs a permission check or the log service is waiting to bind.
/// It does not sample the screen.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let preferences = PreferencesController()
    private let scrollTool: ScrollFlipTool
    private let eyedropperTool: EyedropperTool
    private let logTool: LogServiceController
    private let panel: ToolPanelController
    private let gesture = CommandGestureMonitor()
    private var surface = ToolSurface()
    private let registry = ToolPanelRegistry()
    private var panelNotice = ""
    private let power = ResponsivenessAssertion()
    private let settings: SettingsWindowController
    private let loginItem = NSMenuItem()
    private var timer: Timer?
    private var displayedSymbol: String?

    override init() {
        scrollTool = ScrollFlipTool(preferences: preferences)
        eyedropperTool = EyedropperTool(preferences: preferences)
        logTool = LogServiceController(preferences: preferences)
        panel = ToolPanelController()
        settings = SettingsWindowController(preferences: preferences)
        super.init()
        scrollTool.onActivityChanged = { [weak self] in self?.syncChrome() }
        eyedropperTool.onActivityChanged = { [weak self] in self?.syncChrome() }
        eyedropperTool.onPhaseChanged = { [weak self] inspecting in
            guard let self else { return }
            if inspecting {
                self.surface.noteLoupeBegan()
            } else {
                self.surface.noteLoupeEnded()
            }
            self.syncChrome()
        }
        logTool.onChange = { [weak self] in
            self?.refreshPanel()
            self?.syncChrome()
        }
        scrollTool.presentAlert = { [weak self] message, action in
            self?.present(message, then: action)
        }
        eyedropperTool.presentAlert = { [weak self] message, action in
            self?.present(message, then: action)
        }
        preferences.onChange = { [weak self] updated in
            self?.apply(updated)
        }
        settings.onChanged = { [weak self] in
            self?.syncChrome()
        }
        panel.onActivate = { [weak self] id in
            self?.activate(id)
        }
        panel.onNewSession = { [weak self] in
            self?.performSurface(.newLogSession)
        }
        panel.onClearSession = { [weak self] in
            self?.performSurface(.clearLogSession)
        }
        panel.onCopyInstructions = { [weak self] in
            self?.performSurface(.copyLogInstructions)
        }
        panel.onUserDismiss = { [weak self] in
            self?.surface.userDismissedPanel()
        }
        gesture.onDoubleCommand = { [weak self] in
            guard let self else { return }
            let effect = self.surface.doubleCommand()
            self.performSurface(effect)
        }
        gesture.onEscape = { [weak self] in
            guard let self, let effect = self.surface.escape() else { return false }
            self.performSurface(effect)
            return true
        }
    }

    func start() {
        loadWebTools()
        buildMenu()
        gesture.start()
        apply(preferences.preferences)
        PermissionPrompts.promptIfNeeded(preferences: preferences.preferences)
        ensureTimer()
        syncChrome()
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        settings.close()
        panel.dismissProgrammatically()
        gesture.stop()
        scrollTool.shutdown()
        eyedropperTool.shutdown()
        logTool.shutdown()
        power.setNeeded(false)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        let title = NSMenuItem(title: ChineseCopy.appName, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let version = NSMenuItem(title: ChineseCopy.versionLine(AppInfo.version), action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        menu.addItem(.separator())

        let openPanel = NSMenuItem(title: ChineseCopy.openToolPanel, action: #selector(openToolPanel), keyEquivalent: "")
        openPanel.target = self
        menu.addItem(openPanel)
        menu.addItem(.separator())

        scrollTool.install(into: menu)
        menu.addItem(.separator())
        eyedropperTool.install(into: menu)
        menu.addItem(.separator())
        logTool.install(into: menu)
        menu.addItem(.separator())

        loginItem.target = self
        loginItem.action = #selector(toggleLogin)
        menu.addItem(loginItem)

        let settingsItem = NSMenuItem(title: ChineseCopy.settings, action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quit = NSMenuItem(
            title: ChineseCopy.quit,
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
        refreshLoginItem()
    }

    func menuWillOpen(_ menu: NSMenu) {
        scrollTool.refresh()
        eyedropperTool.refresh()
        gesture.refreshAccessibility()
        refreshLoginItem()
        syncChrome()
    }

    private func apply(_ updated: ToolPreferences) {
        scrollTool.apply(preferences: updated)
        eyedropperTool.apply(preferences: updated)
        logTool.apply(enabled: updated.logServiceEnabled)
        ensureTimer()
        syncChrome()
        refreshPanel()
    }

    private func ensureTimer() {
        let needed = scrollTool.wantsPeriodicRefresh
            || eyedropperTool.wantsPeriodicRefresh
            || logTool.wantsPeriodicRefresh
            || gesture.needsAccessibilityRetry
        if needed, timer == nil {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        PermissionPrompts.promptIfNeeded(preferences: preferences.preferences)
        gesture.refreshAccessibility()
        if scrollTool.wantsPeriodicRefresh {
            scrollTool.periodicRefresh()
        }
        if eyedropperTool.wantsPeriodicRefresh {
            eyedropperTool.periodicRefresh()
        }
        if logTool.wantsPeriodicRefresh {
            logTool.periodicRefresh()
        }
        ensureTimer()
        syncChrome()
    }

    private func syncChrome() {
        let active = scrollTool.featureEnabled || eyedropperTool.isInspecting || preferences.preferences.eyedropperEnabled || logTool.isRunning
        power.setNeeded(scrollTool.featureEnabled || eyedropperTool.isInspecting)
        applyIcon(active: active && (AccessibilityPermission.isTrusted || scrollTool.featureEnabled || logTool.isRunning))
        settings.refresh()
    }

    private func applyIcon(active: Bool) {
        let symbol = active ? "eyedropper.halffull" : "eyedropper"
        if displayedSymbol == symbol, statusItem.button?.image != nil {
            return
        }
        displayedSymbol = symbol
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let configured = NSImage(systemSymbolName: symbol, accessibilityDescription: ChineseCopy.appName)?
            .withSymbolConfiguration(configuration)
        let fallback = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: ChineseCopy.appName)
        if let image = configured ?? fallback {
            image.isTemplate = true
            statusItem.button?.image = image
            statusItem.button?.title = ""
        } else {
            statusItem.button?.title = "具"
        }
        statusItem.button?.appearsDisabled = !active
        statusItem.button?.toolTip = ChineseCopy.appName
    }

    private func refreshLoginItem() {
        switch LoginItemController.status {
        case .enabled:
            loginItem.title = ChineseCopy.launchAtLogin
            loginItem.state = .on
        case .requiresApproval:
            loginItem.title = ChineseCopy.launchNeedsApproval
            loginItem.state = .mixed
        default:
            loginItem.title = ChineseCopy.launchAtLogin
            loginItem.state = .off
        }
    }

    @objc private func toggleLogin() {
        switch LoginItemController.status {
        case .requiresApproval:
            present(ChineseCopy.loginApproval) {
                LoginItemController.openSettings()
            }
        case .enabled:
            if let message = LoginItemController.setEnabled(false) {
                present(message, then: nil)
            }
        default:
            if let message = LoginItemController.setEnabled(true) {
                present(message, then: nil)
            } else if LoginItemController.status == .requiresApproval {
                present(ChineseCopy.loginApproval) {
                    LoginItemController.openSettings()
                }
            }
        }
        refreshLoginItem()
    }

    @objc private func openSettings() {
        settings.show()
    }

    @objc private func openToolPanel() {
        performSurface(surface.openFromMenu())
    }

    private func activate(_ id: String) {
        if let tool = registry.webTools.first(where: { $0.id == id }) {
            openWebTool(tool)
            return
        }
        if let effect = surface.activate(id) {
            performSurface(effect)
            return
        }
        let matched = registry.extras.first { $0.id == id }
        if matched != nil {
            panelNotice = ChineseCopy.toolHasNoAction
            refreshPanel()
        }
    }

    /// Closes the panel after the browser accepts the page, so the panel does not sit on top of it.
    private func openWebTool(_ tool: WebToolRegistration) {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("WebTools", isDirectory: true),
              let page = WebToolCatalog.fileURL(root: root, relativePath: tool.relativePath),
              FileManager.default.fileExists(atPath: page.path) else {
            panelNotice = ChineseCopy.webToolMissing
            refreshPanel()
            return
        }
        guard NSWorkspace.shared.open(page) else {
            panelNotice = ChineseCopy.webToolOpenFailed
            refreshPanel()
            return
        }
        panel.dismissProgrammatically()
        surface.userDismissedPanel()
    }

    private func loadWebTools() {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "txt", subdirectory: "WebTools"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }
        for tool in WebToolCatalog.parse(text) {
            registry.registerWebTool(tool)
        }
    }

    private func performSurface(_ effect: ToolSurfaceEffect) {
        switch effect {
        case .showPanel:
            showPanel()
        case .hidePanel:
            panel.dismissProgrammatically()
        case .cancelLoupe:
            panel.dismissProgrammatically()
            eyedropperTool.cancelInspection()
        case .startLoupe:
            panel.dismissProgrammatically()
            surface.userDismissedPanel()
            eyedropperTool.beginFromPanel()
            if eyedropperTool.isInspecting {
                surface.noteLoupeBegan()
            }
        case .toggleScroll:
            preferences.update { $0.scrollFlipEnabled.toggle() }
        case .toggleLogService:
            preferences.update { $0.logServiceEnabled.toggle() }
        case .newLogSession:
            panelNotice = logTool.newSession()
            refreshPanel()
        case .clearLogSession:
            panelNotice = logTool.clearCurrent()
            refreshPanel()
        case .copyLogInstructions:
            copyInstructions()
        case .replaceLoupeWithPanel:
            // openFromMenu already moved the phase to the panel.
            eyedropperTool.cancelInspection()
            showPanel()
        }
    }

    private func showPanel() {
        panel.present(items: panelItems(), notice: panelNotice)
    }

    private func refreshPanel() {
        guard panel.window?.isVisible == true else { return }
        panel.update(items: panelItems(), notice: panelNotice)
    }

    private func panelItems() -> [ToolPanelItem] {
        registry.items(
            scrollOn: preferences.preferences.scrollFlipEnabled,
            eyedropperEnabled: preferences.preferences.eyedropperEnabled,
            logRunning: logTool.isRunning,
            logStatus: logTool.statusLine()
        )
    }

    private func copyInstructions() {
        guard let text = logTool.instructions() else {
            panelNotice = ChineseCopy.logDirectoryFailed
            refreshPanel()
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        panelNotice = ChineseCopy.logInstructionsCopied
        refreshPanel()
    }

    private func present(_ message: String, then action: (() -> Void)?) {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        let alert = NSAlert()
        alert.messageText = ChineseCopy.appName
        alert.informativeText = message
        alert.alertStyle = .informational
        if action != nil {
            alert.addButton(withTitle: ChineseCopy.openSystemSettings)
            alert.addButton(withTitle: ChineseCopy.ok)
        } else {
            alert.addButton(withTitle: ChineseCopy.ok)
        }
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            action?()
        }
    }
}
