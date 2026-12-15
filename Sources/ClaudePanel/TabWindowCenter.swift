import AppKit
import SwiftUI

extension Notification.Name {
    static let workspaceTabReturned = Notification.Name("ClaudePanelWorkspaceTabReturned")
    static let workspaceSessionStarted = Notification.Name("ClaudePanelWorkspaceSessionStarted")
}

/// Opens individual workspace tabs in their own windows while keeping the
/// same live terminal sessions. The tab is moved out of its source workspace,
/// so each Claude process and TerminalView has exactly one host window.
final class TabWindowCenter: NSObject, NSWindowDelegate {
    static let shared = TabWindowCenter()

    private var windows: [ObjectIdentifier: (window: NSWindow, model: WorkspaceModel)] = [:]

    func open(from workspace: WorkspaceModel, tabID: UUID) {
        guard workspace.allowsTabWindows else { return }
        guard windows.count < 20 else { return }
        guard let detached = workspace.detachTabToWindow(tabID) else { return }
        let model = detached.model
        let title = detached.title

        // Let SwiftUI remove the tab's TerminalViews from the source workspace
        // before the same NSViews are installed in the new window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self else { return }
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Claude 面板 · \(title)"
            window.minSize = NSSize(width: 720, height: 520)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(
                rootView: TabWindowContent(
                    model: model,
                    returnToWorkspace: {
                        TabWindowCenter.shared.returnToWorkspace(model: model)
                    }
                )
            )
            window.center()
            if self.windows.count > 0 {
                window.cascadeTopLeft(from: NSPoint(x: window.frame.minX + 24, y: window.frame.maxY - 24))
            }
            self.windows[ObjectIdentifier(window)] = (window, model)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        guard let entry = windows.removeValue(forKey: ObjectIdentifier(window)) else { return }
        entry.model.stopAllSessions()
    }

    func returnToWorkspace(model: WorkspaceModel) {
        guard let primary = WorkspaceModel.primary else {
            let alert = NSAlert()
            alert.messageText = "无法收回工作区"
            alert.informativeText = "主窗口已关闭。请重新打开 Claude 面板后再试。"
            alert.alertStyle = .warning
            alert.runModal()
            return
        }
        guard let key = windows.first(where: { $0.value.model === model })?.key,
              let entry = windows.removeValue(forKey: key) else {
            return
        }
        entry.window.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard primary.adoptTabs(from: model) else { return }
            NotificationCenter.default.post(name: .workspaceTabReturned, object: nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Cross-window session lookup

    func terminalSession(forSessionID sessionID: String) -> VMTerminalSession? {
        for entry in windows.values {
            if let session = entry.model.terminalSession(forSessionID: sessionID) {
                return session
            }
        }
        return nil
    }

    func screenSnapshot(forSessionID sessionID: String) -> String? {
        terminalSession(forSessionID: sessionID)?.screenSnapshot()
    }

    func screenIsGenerating(forSessionID sessionID: String) -> Bool {
        terminalSession(forSessionID: sessionID)?.screenIsGenerating() ?? false
    }

    func terminalStatus(forSessionID sessionID: String) -> TerminalScreenStatus? {
        terminalSession(forSessionID: sessionID)?.screenStatus()
    }

    @discardableResult
    func focusWindow(forSessionID sessionID: String) -> Bool {
        for entry in windows.values
        where entry.model.terminalSession(forSessionID: sessionID) != nil {
            entry.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        return false
    }

    @discardableResult
    func sendPrompt(forSessionID sessionID: String, text: String) -> Bool {
        for entry in windows.values {
            guard let session = entry.model.terminalSession(forSessionID: sessionID) else { continue }
            if !session.running {
                let config = entry.model.paneConfig(forSessionID: sessionID)
                session.resume(
                    id: sessionID,
                    cwd: config?.cwd ?? VMHelper.guestHome,
                    skipPermissions: config?.skipPermissions ?? true
                )
            }
            session.sendPrompt(text)
            entry.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        return false
    }
}

private struct TabWindowContent: View {
    @ObservedObject var model: WorkspaceModel
    let returnToWorkspace: () -> Void
    @AppStorage("themePreset") private var themePreset = ThemePalette.studio.id

    var body: some View {
        WorkspaceView(
            model: model,
            allowsTabWindows: false,
            returnToWorkspace: returnToWorkspace
        )
        .id(themePreset)
        .onChange(of: themePreset) { _, _ in
            model.applyThemeToSessions()
        }
    }
}
