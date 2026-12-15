import AppKit
import PersonalToolsCore

/// Small centered panel, opened by a Command double-tap. One row per tool.
final class ToolPanelController: NSWindowController, NSWindowDelegate {
    var onActivate: ((String) -> Void)?
    var onNewSession: (() -> Void)?
    var onClearSession: (() -> Void)?
    var onCopyInstructions: (() -> Void)?
    var onUserDismiss: (() -> Void)?

    private let effectView = NSVisualEffectView()
    private let scrollView = NSScrollView()
    private let listView = FlippedDocumentView()
    private let stack = NSStackView()
    private var suppressResign = false
    private var items: [ToolPanelItem] = []
    private var notice = ""

    init() {
        let panel = ToolPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        super.init(window: panel)
        panel.delegate = self
        buildChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func present(items: [ToolPanelItem], notice: String) {
        self.items = items
        self.notice = notice
        rebuild()
        placeOnMouseScreen()
        suppressResign = true
        window?.makeKeyAndOrderFront(nil)
        suppressResign = false
    }

    func update(items: [ToolPanelItem], notice: String) {
        self.items = items
        self.notice = notice
        guard window?.isVisible == true else { return }
        rebuild()
    }

    func dismissProgrammatically() {
        suppressResign = true
        window?.orderOut(nil)
        suppressResign = false
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !suppressResign, window?.isVisible == true else { return }
        dismissProgrammatically()
        onUserDismiss?()
    }

    private func buildChrome() {
        guard let content = window?.contentView else { return }
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.masksToBounds = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(effectView)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = listView
        effectView.addSubview(scrollView)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = true
        listView.addSubview(stack)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: content.topAnchor),
            effectView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scrollView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -12)
        ])
    }

    private func rebuild() {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        stack.addArrangedSubview(header(ChineseCopy.appName, size: 13, weight: .semibold, color: .labelColor))
        stack.addArrangedSubview(header(ChineseCopy.panelHint, size: 12, weight: .regular, color: .secondaryLabelColor))
        if !notice.isEmpty {
            stack.addArrangedSubview(header(notice, size: 12, weight: .medium, color: .labelColor))
        }
        var lastSection = ""
        for item in items {
            if !item.section.isEmpty, item.section != lastSection {
                stack.addArrangedSubview(header(item.section, size: 12, weight: .semibold, color: .secondaryLabelColor))
                lastSection = item.section
            }
            stack.addArrangedSubview(row(for: item))
        }
        let width: CGFloat = 488
        stack.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        stack.layoutSubtreeIfNeeded()
        let contentHeight = max(stack.fittingSize.height, 40)
        stack.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
        listView.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
        let limit = windowHeightLimit()
        resize(height: min(limit, max(220, contentHeight + 28)))
    }

    private func windowHeightLimit() -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame.height ?? 800
        return min(720, max(320, visible - 96))
    }

    private func row(for item: ToolPanelItem) -> NSView {
        let column = NSStackView()
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false

        let line = NSStackView()
        line.orientation = .horizontal
        line.alignment = .centerY
        line.spacing = 10
        line.translatesAutoresizingMaskIntoConstraints = false

        if let icon = ToolIcon.panel(item.id) {
            let iconButton = NSButton()
            iconButton.identifier = NSUserInterfaceItemIdentifier(item.id)
            iconButton.target = self
            iconButton.action = #selector(rowClicked(_:))
            iconButton.isBordered = false
            iconButton.image = icon
            iconButton.imagePosition = .imageOnly
            iconButton.imageScaling = .scaleProportionallyDown
            iconButton.translatesAutoresizingMaskIntoConstraints = false
            iconButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
            iconButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
            line.addArrangedSubview(iconButton)
        }

        let button = NSButton()
        button.identifier = NSUserInterfaceItemIdentifier(item.id)
        button.target = self
        button.action = #selector(rowClicked(_:))
        button.isBordered = false
        button.alignment = .left
        button.bezelStyle = .recessed
        (button.cell as? NSButtonCell)?.wraps = true
        button.attributedTitle = rowTitle(item)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.addArrangedSubview(button)
        column.addArrangedSubview(line)
        line.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true

        if item.id == ToolIDs.logService {
            let actions = NSStackView()
            actions.orientation = .horizontal
            actions.spacing = 8
            actions.addArrangedSubview(smallButton(ChineseCopy.logNewSession, action: #selector(newSession)))
            actions.addArrangedSubview(smallButton(ChineseCopy.logClearSession, action: #selector(clearSession)))
            actions.addArrangedSubview(smallButton(ChineseCopy.logCopyInstructions, action: #selector(copyInstructions)))
            column.addArrangedSubview(actions)
        }

        let wrap = NSView()
        wrap.wantsLayer = true
        wrap.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        wrap.layer?.cornerRadius = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
            column.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 10),
            column.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -10),
            column.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -8),
            wrap.widthAnchor.constraint(equalToConstant: 488)
        ])
        return wrap
    }

    private func rowTitle(_ item: ToolPanelItem) -> NSAttributedString {
        let mark = item.isToggle ? (item.isOn ? "开  " : "关  ") : ""
        let title = NSMutableAttributedString(
            string: mark + item.title + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
        )
        title.append(NSAttributedString(
            string: item.status,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        ))
        return title
    }

    private func header(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.preferredMaxLayoutWidth = 488
        return label
    }

    private func smallButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    private func resize(height: CGFloat) {
        guard let window else { return }
        let origin = window.frame.origin
        window.setContentSize(NSSize(width: 520, height: height))
        if window.isVisible {
            window.setFrameOrigin(origin)
        }
    }

    private func placeOnMouseScreen() {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let size = window.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + 36
        )
        window.setFrameOrigin(origin)
    }

    @objc private func rowClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onActivate?(id)
    }

    @objc private func newSession() { onNewSession?() }
    @objc private func clearSession() { onClearSession?() }
    @objc private func copyInstructions() { onCopyInstructions?() }
}

/// Top-left origin so the tool list starts at the top of the scroll view.
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Borderless panels cannot become key unless a subclass says so.
/// Escape only reaches us when the panel is key.
final class ToolPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

}
