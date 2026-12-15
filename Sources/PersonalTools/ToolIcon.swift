import AppKit
import PersonalToolsCore

/// Icons shipped in the app bundle. Panel marks are colored and different for
/// each tool. Menu-bar marks are black templates of the twelve-square app icon,
/// one filled and one lighter, so a light or dark bar can tint them.
enum ToolIcon {
    static func panel(_ id: String) -> NSImage? {
        if let image = bundled(name: id, directory: "ToolIcons", pointSize: 22, template: false) {
            return image
        }
        guard let symbol = panelSymbols[id] else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    static func menuBar(active: Bool) -> NSImage? {
        bundled(name: active ? "active" : "idle", directory: "MenuBar", pointSize: 18, template: true)
    }

    private static let panelSymbols = [
        ToolIDs.scrollFlip: "arrow.up.arrow.down",
        ToolIDs.eyedropper: "eyedropper",
        ToolIDs.logService: "list.bullet.rectangle",
        "web-json": "curlybraces",
        "web-text-diff": "arrow.left.arrow.right",
        "web-qr": "qrcode",
        "web-timestamp": "clock",
        "web-image-compress": "arrow.down.right.and.arrow.up.left",
        "web-image-crop": "crop",
        "web-image-graffiti": "scribble",
        "web-map-align": "map",
        "web-seo": "magnifyingglass"
    ]

    private static func bundled(name: String, directory: String, pointSize: CGFloat, template: Bool) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: directory),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.size = NSSize(width: pointSize, height: pointSize)
        image.isTemplate = template
        return image
    }
}
