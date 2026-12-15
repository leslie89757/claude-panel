import Foundation

enum VMPathMapper {
    static let sharedRoot = "/Volumes/My Shared Files/Home"

    static func vmPath(
        for url: URL,
        hostHome: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String? {
        let path = url.standardizedFileURL.path
        if path == sharedRoot || path.hasPrefix(sharedRoot + "/") {
            return path
        }

        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedHome = URL(fileURLWithPath: hostHome)
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        if resolved == resolvedHome {
            return sharedRoot
        }
        if resolved.hasPrefix(resolvedHome + "/") {
            return sharedRoot + String(resolved.dropFirst(resolvedHome.count))
        }
        return nil
    }

    static func hostPath(
        forVMPath path: String,
        hostHome: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String? {
        var normalized = path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        if normalized == sharedRoot {
            return hostHome
        }
        if normalized.hasPrefix(sharedRoot + "/") {
            return hostHome + String(normalized.dropFirst(sharedRoot.count))
        }
        return nil
    }
}
