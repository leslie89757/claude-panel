import SwiftUI
import AppKit
import SwiftTerm

struct TerminalPane: View {
    @StateObject private var session = VMTerminalSession()
    @State private var cwd = VMHelper.guestHome
    @State private var resumeID = ""
    @State private var skipPermissions = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("cwd", text: $cwd)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                TextField("resume session id", text: $resumeID)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                Toggle("跳过权限", isOn: $skipPermissions)
                    .toggleStyle(.checkbox)
                Button("新会话") {
                    session.startNew(cwd: cwd, skipPermissions: skipPermissions)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.running)
                Button("继续最近") {
                    session.continueLast(cwd: cwd, skipPermissions: skipPermissions)
                }
                .disabled(session.running)
                Button("恢复") {
                    session.resume(id: resumeID, cwd: cwd, skipPermissions: skipPermissions)
                }
                .disabled(session.running || resumeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                Text(session.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("\(session.cols)×\(session.rows)")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                Menu("命令") {
                    Button("/status") { session.sendText("/status\r") }
                    Button("/mcp") { session.sendText("/mcp\r") }
                    Divider()
                    Button("/exit") { session.sendText("/exit\r") }
                }
                .frame(width: 66)
                .disabled(!session.running)
                Button("关闭") { session.stop() }
                    .disabled(!session.running)
            }
            .padding(10)

            Divider()

            TerminalRepresentable(session: session)
                .onAppear {
                    DispatchQueue.main.async {
                        session.terminalView.window?.makeFirstResponder(session.terminalView)
                    }
                }
        }
    }
}

struct TerminalRepresentable: NSViewRepresentable {
    let session: VMTerminalSession

    final class Coordinator {
        weak var window: NSWindow?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> TerminalView {
        context.coordinator.window = session.terminalView.window
        return session.terminalView
    }

    func updateNSView(_ nsView: TerminalView, context: Context) {
        if context.coordinator.window !== nsView.window {
            context.coordinator.window = nsView.window
            for delay in [0.05, 0.3, 0.9, 1.8] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    nsView.terminal.updateFullScreen()
                    nsView.needsDisplay = true
                }
            }
        }
        nsView.needsDisplay = true
    }
}
