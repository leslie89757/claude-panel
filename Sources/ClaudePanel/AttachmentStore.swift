import AppKit
import Foundation

struct PreparedAttachment: Identifiable {
    let id = UUID()
    let name: String
    let hostPath: String?
    let vmPath: String
    let thumbnail: NSImage?
}

enum AttachmentStore {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude-panel-attachments", isDirectory: true)
    }

    static func preparePasteboard(_ pasteboard: NSPasteboard) -> [PreparedAttachment] {
        let urls = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if !urls.isEmpty {
            return urls.compactMap(prepareFileURL)
        }
        if let image = NSImage(pasteboard: pasteboard) {
            return [prepareImage(image)].compactMap { $0 }
        }
        return []
    }

    static func prepareFileURL(_ url: URL) -> PreparedAttachment? {
        let standardized = url.standardizedFileURL
        if let vmPath = VMPathMapper.vmPath(for: standardized) {
            return PreparedAttachment(
                name: standardized.lastPathComponent,
                hostPath: standardized.path,
                vmPath: vmPath,
                thumbnail: NSWorkspace.shared.icon(forFile: standardized.path)
            )
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let copied = copyIntoStore(standardized),
              let vmPath = VMPathMapper.vmPath(for: copied) else {
            return nil
        }
        return PreparedAttachment(
            name: standardized.lastPathComponent,
            hostPath: copied.path,
            vmPath: vmPath,
            thumbnail: NSWorkspace.shared.icon(forFile: copied.path)
        )
    }

    static func prepareImage(_ image: NSImage) -> PreparedAttachment? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let name = "pasted-\(timestamp()).png"
            let url = directory.appendingPathComponent(name)
            try png.write(to: url, options: .atomic)
            guard let vmPath = VMPathMapper.vmPath(for: url) else { return nil }
            return PreparedAttachment(
                name: name,
                hostPath: url.path,
                vmPath: vmPath,
                thumbnail: NSImage(data: png)
            )
        } catch {
            return nil
        }
    }

    private static func copyIntoStore(_ url: URL) -> URL? {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let name = "\(timestamp())-\(url.lastPathComponent)"
            let destination = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) {
                return destination
            }
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date())
    }
}
