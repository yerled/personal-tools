import Foundation

/// A web page shipped inside the app and opened in the default browser.
public struct WebToolRegistration: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var relativePath: String

    public init(id: String, title: String, relativePath: String) {
        self.id = id
        self.title = title
        self.relativePath = relativePath
    }
}

/// Parses `WebTools/catalog.txt`. One tool per line: id, title, relative path, separated by tabs.
public enum WebToolCatalog {
    public static let sectionTitle = "网页工具"
    public static let openStatus = "在浏览器中打开"

    public static func parse(_ text: String) -> [WebToolRegistration] {
        var tools: [WebToolRegistration] = []
        var seen: Set<String> = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 else { continue }
            let id = parts[0].trimmingCharacters(in: .whitespaces)
            let title = parts[1].trimmingCharacters(in: .whitespaces)
            let relativePath = parts[2].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !title.isEmpty, isSafeRelativePath(relativePath), seen.insert(id).inserted else {
                continue
            }
            tools.append(WebToolRegistration(id: id, title: title, relativePath: relativePath))
        }
        return tools
    }

    /// Rejects absolute paths and any `..` segment so a catalog line cannot leave the web root.
    public static func isSafeRelativePath(_ path: String) -> Bool {
        if path.isEmpty || path.hasPrefix("/") || path.contains("\\") || path.contains("\0") {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if parts.isEmpty || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return false
        }
        return true
    }

    /// Resolves a catalog path and returns nil when it would escape `root`.
    public static func fileURL(root: URL, relativePath: String) -> URL? {
        guard isSafeRelativePath(relativePath) else { return nil }
        let rootURL = root.standardizedFileURL
        let page = rootURL.appendingPathComponent(relativePath).standardizedFileURL
        let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard page.path.hasPrefix(prefix) else { return nil }
        return page
    }
}
