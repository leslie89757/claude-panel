import AppKit
import SwiftUI

/// Hosts the workspace in its own macOS window so the main window can keep
/// showing management while the CLI stays visible beside it. The detached
/// window uses the same WorkspaceModel, so tabs and terminal sessions are
/// shared rather than duplicated.
final class WorkspaceWindowHost: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isDetached = false

    private var window: NSWindow?

    func open(model: WorkspaceModel) {
        if window != nil {
            focus()
            return
        }
        isDetached = true
        // Let SwiftUI remove the workspace from the main window before the
        // same TerminalView instances are installed in the new window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, self.window == nil, self.isDetached else { return }
            let content = WorkspaceWindowContent(model: model, host: self)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Claude 面板 · 工作区"
            window.minSize = NSSize(width: 900, height: 600)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: content)
            window.setFrameAutosaveName("ClaudePanelWorkspaceWindow")
            window.center()
            self.window = window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func focus() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Focuses the detached workspace window if it is actually open. If the
    /// host still believes it is detached but the window is gone, clears the
    /// stale flag so the workspace can be shown in the main window again.
    @discardableResult
    func focusIfOpen() -> Bool {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        if isDetached {
            isDetached = false
        }
        return false
    }

    func close() {
        window?.close()
    }

    func reattach() {
        if let window = window {
            window.close()
        } else if isDetached {
            isDetached = false
        }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        DispatchQueue.main.async { [weak self] in
            self?.isDetached = false
        }
    }

    deinit {
        window?.close()
    }
}

private struct WorkspaceWindowContent: View {
    @ObservedObject var model: WorkspaceModel
    let host: WorkspaceWindowHost
    @AppStorage("themePreset") private var themePreset = ThemePalette.studio.id

    var body: some View {
        WorkspaceView(model: model, windowHost: host, windowed: true)
            .frame(minWidth: 900, minHeight: 600)
            .id(themePreset)
            .onChange(of: themePreset) { _, _ in
                model.applyThemeToSessions()
            }
    }
}
