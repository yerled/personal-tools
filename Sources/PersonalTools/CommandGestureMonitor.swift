import AppKit
import PersonalToolsCore

/// Watches Command taps for the whole app, not only while the eyedropper is on.
///
/// The recognizer still ignores holds and Command chords. Events are observed.
/// Escape is swallowed only when the panel or the loupe consumes it.
final class CommandGestureMonitor {
    private var detector = CommandDoubleTapDetector()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var installed = false

    var onDoubleCommand: (() -> Void)?
    /// Return true to swallow Escape.
    var onEscape: (() -> Bool)?

    var needsAccessibilityRetry: Bool { installed && globalMonitor == nil }

    func start() {
        guard !installed else {
            refreshAccessibility()
            return
        }
        installed = true
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            let swallow = self.ingest(event)
            return swallow ? nil : event
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        guard installed else { return }
        if globalMonitor == nil, AccessibilityPermission.isTrusted {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
                _ = self?.ingest(event)
            }
        }
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        globalMonitor = nil
        localMonitor = nil
        installed = false
        detector.reset()
    }

    /// True when this Escape should not reach the rest of the app.
    private func ingest(_ event: NSEvent) -> Bool {
        if event.type == .keyDown, event.keyCode == InputTapSpec.escapeKeyCode {
            return onEscape?() ?? false
        }
        let modifiers = CocoaModifierRawValue.flags(from: event.modifierFlags.rawValue)
        let pointer: PointerDeviceEvent
        switch event.type {
        case .flagsChanged:
            pointer = .flagsChanged(modifiers, time: event.timestamp)
        case .keyDown:
            pointer = .keyDown(keyCode: event.keyCode, modifiers: modifiers, time: event.timestamp)
        default:
            return false
        }
        if detector.receive(pointer) == .recognized {
            onDoubleCommand?()
        }
        return false
    }
}
