import SwiftUI
import AppKit
import Darwin

private let home = FileManager.default.homeDirectoryForCurrentUser.path
private let binDir = home + "/.local/bin"
private let vmClaude = binDir + "/vm-claude"
private let vmYolo = binDir + "/vm-claude-yolo"
private let vmRun = binDir + "/vm-run"

private func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        for delay in [0.4, 1.2, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Self.ensureWindowsOnScreen()
            }
        }
    }

    private static func ensureWindowsOnScreen() {
        let screens = NSScreen.screens
        guard let main = screens.first else { return }
        let visible = main.visibleFrame
        for window in NSApp.windows where window.frame.width > 0 && window.frame.height > 0 {
            if screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                continue
            }
            var frame = window.frame
            frame.origin.x = visible.midX - frame.width / 2
            frame.origin.y = visible.midY - frame.height / 2
            window.setFrame(frame, display: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct ClaudePanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Claude 面板", id: "panel") {
            RootView()
                .frame(minWidth: 1040, minHeight: 700)
        }
        .defaultSize(width: 1180, height: 820)
        .defaultPosition(.center)
        .windowStyle(.hiddenTitleBar)
        .commands {
            WorkspaceCommands()
        }

        WindowGroup("会话", id: "session-window", for: DetachedSession.self) { payload in
            if let detached = payload.wrappedValue {
                DetachedSessionWindow(payload: detached)
            } else {
                Text("无会话")
            }
        }
    }
}

struct DetachedSessionWindow: View {
    @StateObject private var workspace: WorkspaceModel

    init(payload: DetachedSession) {
        _workspace = StateObject(wrappedValue: WorkspaceModel(detached: payload))
    }

    var body: some View {
        WorkspaceView(model: workspace)
            .frame(minWidth: 700, minHeight: 500)
            .onDisappear {
                workspace.stopAllSessions()
            }
    }
}

enum MainTab: Hashable {
    case workspace
    case management
    case control
}

struct RootView: View {
    @StateObject private var workspace = WorkspaceModel()
    @StateObject private var management = ManagementModel()
    @StateObject private var control = ControlModel()
    @StateObject private var workspaceWindow = WorkspaceWindowHost()
    @StateObject private var accountUsage = AccountUsageModel()
    @State private var mainTab: MainTab = .workspace
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @AppStorage("themePreset") private var themePreset = ThemePalette.studio.id

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(
                selection: $mainTab,
                appearanceMode: $appearanceMode,
                themePreset: $themePreset,
                workspace: workspace,
                management: management,
                accountUsage: accountUsage,
                collapsed: $sidebarCollapsed,
                switchToWorkspace: {
                    if !workspaceWindow.focusIfOpen() {
                        mainTab = .workspace
                    }
                }
            )

            ZStack {
                Theme.contentBackground
                switch mainTab {
                case .workspace:
                    if workspaceWindow.isDetached {
                        WorkspaceDetachedPlaceholder(
                            showWindow: {
                                if !workspaceWindow.focusIfOpen() {
                                    workspaceWindow.open(model: workspace)
                                }
                            },
                            reattach: { workspaceWindow.reattach() }
                        )
                    } else {
                        WorkspaceView(model: workspace, windowHost: workspaceWindow)
                    }
                case .management:
                    ManagementView(
                        workspace: workspace,
                        model: management,
                        windowHost: workspaceWindow,
                        switchToWorkspace: {
                            if !workspaceWindow.focusIfOpen() {
                                mainTab = .workspace
                            }
                        }
                    )
                case .control:
                    ContentView(model: control)
                }
            }
        }
        .id(themePreset)
        .tint(Theme.accent)
        .animation(.easeInOut(duration: 0.16), value: sidebarCollapsed)
        .onAppear {
            applyAppearance()
            accountUsage.start()
            if management.projects.isEmpty {
                management.refreshProjects()
            }
        }
        .onChange(of: appearanceMode) { _, _ in applyAppearance() }
        .onChange(of: themePreset) { _, _ in
            workspace.applyThemeToSessions()
        }
        .onReceive(NotificationCenter.default.publisher(for: .workspaceTabReturned)) { _ in
            if workspaceWindow.isDetached {
                workspaceWindow.focus()
            } else {
                mainTab = .workspace
            }
        }
    }

    private func applyAppearance() {
        switch appearanceMode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }
}

private struct WorkspaceDetachedPlaceholder: View {
    let showWindow: () -> Void
    let reattach: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.6))
                .frame(width: 62, height: 62)
                .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(spacing: 5) {
                Text("工作区在独立窗口")
                    .font(.system(size: 15, weight: .semibold))
                Text("CLI 会话显示在“Claude 面板 · 工作区”窗口，主窗口可继续查看管理与会话记录。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            HStack(spacing: 8) {
                Button("显示 CLI 窗口", action: showWindow)
                    .buttonStyle(PrimaryButtonStyle())
                Button("收回主窗口", action: reattach)
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentBackground)
    }
}

struct SidebarView: View {
    @Binding var selection: MainTab
    @Binding var appearanceMode: String
    @Binding var themePreset: String
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var management: ManagementModel
    @ObservedObject var accountUsage: AccountUsageModel
    @Binding var collapsed: Bool
    var switchToWorkspace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if collapsed {
                VStack(spacing: 6) {
                    Button {
                        collapsed = false
                    } label: {
                        AppMark(size: 27)
                    }
                    .buttonStyle(.plain)
                    .help("展开导航")
                    .accessibilityLabel("展开导航")

                    Button {
                        collapsed = false
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 18)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("展开导航")
                    .accessibilityLabel("展开导航")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 44)
                .padding(.bottom, 16)
            } else {
                HStack(spacing: 10) {
                    AppMark(size: 27)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Claude 面板")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text("Parallels · macOS VM")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 4)
                    Button {
                        collapsed = true
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("收起导航")
                    .accessibilityLabel("收起导航")
                }
                .padding(.horizontal, 14)
                .padding(.top, 44)
                .padding(.bottom, 20)
            }

            if !collapsed {
                Text("导航")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
            }

            VStack(spacing: 2) {
                SidebarRow(title: "工作区", icon: "rectangle.split.2x1", selected: selection == .workspace, collapsed: collapsed) {
                    selection = .workspace
                }
                SidebarRow(title: "管理", icon: "folder", selected: selection == .management, collapsed: collapsed) {
                    selection = .management
                }
                SidebarRow(title: "控制面板", icon: "slider.horizontal.3", selected: selection == .control, collapsed: collapsed) {
                    selection = .control
                }
            }
            .padding(.horizontal, collapsed ? 6 : 10)

            if collapsed {
                Spacer()
            } else {
                Rectangle()
                    .fill(Theme.separator)
                    .frame(height: 1)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)

                SidebarLibraryView(
                    model: management,
                    workspace: workspace,
                    openManagement: { selection = .management },
                    openWorkspace: switchToWorkspace
                )
                .frame(maxHeight: .infinity)
            }

            SidebarThemeControl(
                presetID: $themePreset,
                appearanceMode: $appearanceMode,
                collapsed: collapsed
            )
            .frame(maxWidth: collapsed ? .infinity : nil)
            .padding(.horizontal, collapsed ? 0 : 12)
            .padding(.bottom, 8)

            SidebarAccountUsageCard(
                model: accountUsage,
                collapsed: collapsed
            )
            .padding(.horizontal, collapsed ? 0 : 12)
            .padding(.bottom, 14)
        }
        .frame(width: collapsed ? Theme.sidebarCollapsedWidth : Theme.sidebarWidth)
        .background(Theme.sidebarBackground)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.separator).frame(width: 1)
        }
    }
}

struct SidebarAccountUsageCard: View {
    @ObservedObject var model: AccountUsageModel
    let collapsed: Bool

    private var sessionPercent: Int { model.usage?.sessionPercent ?? 0 }
    private var weekPercent: Int { model.usage?.weekPercent ?? 0 }
    private var peakPercent: Int { max(sessionPercent, weekPercent) }

    var body: some View {
        if collapsed {
            Button { model.refresh() } label: {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.09), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: max(0.02, Double(peakPercent) / 100))
                        .stroke(
                            tint(peakPercent),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(peakPercent)%")
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 30, height: 30)
                .frame(maxWidth: .infinity)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityLabel("账号用量")
            .accessibilityValue(helpText)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("账号用量")
                        .font(.system(size: 10, weight: .semibold))
                    Spacer(minLength: 4)
                    if let plan = model.usage?.plan, !plan.isEmpty {
                        Text(plan)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.accent.opacity(0.12), in: Capsule())
                    }
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("刷新用量")
                }
                .foregroundStyle(.secondary)

                if let usage = model.usage, usage.hasData != false {
                    Text(usage.email?.isEmpty == false ? usage.email! : "Claude 账号")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    usageRow(label: "5 小时", percent: usage.sessionPercent, reset: usage.sessionResetsAt)
                    usageRow(label: "7 天", percent: usage.weekPercent, reset: usage.weekResetsAt)

                    if usage.stale == true || model.error != nil {
                        HStack(spacing: 3) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 8))
                            Text("显示上次数据")
                                .font(.system(size: 8))
                        }
                        .foregroundStyle(Theme.orange)
                    }
                } else if model.loading {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                        Text("读取账号用量…")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                } else {
                    Text(model.error ?? "暂无账号用量")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.separator, lineWidth: 1)
            )
            .help(helpText)
            .accessibilityLabel("账号用量")
            .accessibilityValue(helpText)
        }
    }

    private func usageRow(label: String, percent: Int, reset: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(percent)%")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint(percent))
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint(percent))
                        .frame(width: proxy.size.width * min(1, max(0, Double(percent) / 100)))
                }
            }
            .frame(height: 4)

            if let text = resetLabel(reset) {
                Text(text)
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func resetLabel(_ epoch: Double?) -> String? {
        guard let epoch else { return nil }
        let date = Date(timeIntervalSince1970: epoch)
        let calendar = Calendar.current
        let time = DateFormatter()
        time.locale = Locale(identifier: "zh_CN")
        time.dateFormat = "HH:mm"
        if calendar.isDateInToday(date) {
            return "今天 \(time.string(from: date)) 重置"
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "zh_CN")
        day.dateFormat = "M月d日"
        return "\(day.string(from: date)) \(time.string(from: date)) 重置"
    }

    private func tint(_ percent: Int) -> Color {
        if percent >= 90 { return .red }
        if percent >= 70 { return Theme.orange }
        return Theme.accent
    }

    private var helpText: String {
        guard let usage = model.usage else {
            return model.error ?? "账号用量读取中"
        }
        let email = usage.email?.isEmpty == false ? usage.email! : "Claude 账号"
        let session = resetLabel(usage.sessionResetsAt) ?? "重置时间未知"
        let week = resetLabel(usage.weekResetsAt) ?? "重置时间未知"
        return "\(email) · 5 小时 \(usage.sessionPercent)%（\(session)） · 7 天 \(usage.weekPercent)%（\(week)）"
    }
}

struct SidebarRow: View {
    let title: String
    let icon: String
    let selected: Bool
    var collapsed = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                if !collapsed {
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .padding(.horizontal, collapsed ? 0 : 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        selected
                            ? Theme.accent.opacity(0.10)
                            : (hovering ? Color.primary.opacity(0.05) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? Theme.accent.opacity(0.18) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

final class ControlModel: ObservableObject {
    @Published var output = ""
    @Published var prompt = ""
    @Published var vmCommand = ""
    @Published var running = false
    @Published var lastAction = "就绪"

    func sendPrompt() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        capture("一次性提问", [vmClaude, "-p", text])
    }

    func runVMCommand() {
        let text = vmCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        capture("VM 命令", [vmRun, "/bin/zsh", "-lc", text])
    }

    func launch(_ command: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClaudePanel", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("claude-\(UUID().uuidString).command")
        let script = """
        #!/bin/zsh
        export PATH="\(binDir):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        export LANG="en_US.UTF-8"
        export LC_ALL="en_US.UTF-8"
        cd "$HOME"
        \(command)
        """
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-a", "Terminal", file.path]
            try p.run()
            lastAction = "已打开 Terminal"
        } catch {
            output = "无法打开 Terminal：\(error.localizedDescription)"
        }
    }

    func capture(_ title: String, _ args: [String]) {
        guard !running else { return }
        running = true
        lastAction = title
        output = "运行中：\(title)…\n"

        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = args

            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "\(binDir):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            env["LANG"] = "en_US.UTF-8"
            env["LC_ALL"] = "en_US.UTF-8"
            env["HOME"] = home
            p.environment = env

            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe

            var text = ""
            var status: Int32 = -1
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                status = p.terminationStatus
                text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            } catch {
                text = "启动失败：\(error.localizedDescription)"
            }

            let cleaned = stripANSI(text).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                self.output = cleaned.isEmpty ? "(无输出，退出码 \(status))" : cleaned + "\n\n[退出码 \(status)]"
                self.running = false
                self.lastAction = title + " 完成"
            }
        }
    }

    func copyOutput() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(output, forType: .string)
    }
}

struct ContentView: View {
    @ObservedObject var model: ControlModel
    @AppStorage("keepAwakeWhileSessionsRun") private var keepAwake = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("控制面板", subtitle: "宿主机 → Parallels macOS VM · Claude bridge") {
                HStack(spacing: 8) {
                    if model.running {
                        ProgressView().controlSize(.small)
                    }
                    Badge(
                        text: model.running ? "运行中" : "就绪",
                        color: model.running ? Theme.orange : Theme.green,
                        icon: model.running ? "clock.fill" : "checkmark"
                    )
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SectionCard("启动 Claude", icon: "play.circle") {
                        VStack(alignment: .leading, spacing: 8) {
                            ActionTile(title: "交互模式", icon: "play.circle", subtitle: "vm-claude · 打开 Terminal", actionText: "启动") {
                                model.launch("\(vmClaude)")
                            }
                            ActionTile(title: "跳过权限", icon: "bolt.circle", tint: Theme.orange, subtitle: "dangerously-skip-permissions", actionText: "启动") {
                                model.launch("\(vmYolo)")
                            }
                            ActionTile(title: "继续上次", icon: "arrow.uturn.left.circle", subtitle: "恢复最近一次会话", actionText: "启动") {
                                model.launch("\(vmClaude) --continue")
                            }
                            ActionTile(title: "恢复会话", icon: "clock.arrow.circlepath", subtitle: "按会话 ID 恢复", actionText: "启动") {
                                model.launch("\(vmClaude) --resume")
                            }
                        }
                        .disabled(model.running)
                        .opacity(model.running ? 0.55 : 1)
                    }

                    SectionCard("信息 / 诊断", icon: "stethoscope") {
                        VStack(alignment: .leading, spacing: 8) {
                            ActionTile(title: "版本", icon: "number.circle", subtitle: "Claude Code 版本", actionText: "检查") {
                                model.capture("版本", [vmClaude, "--version"])
                            }
                            ActionTile(title: "登录状态", icon: "person.badge.key", subtitle: "检查 Claude 登录状态", actionText: "检查") {
                                model.capture("登录状态", [vmClaude, "auth", "status"])
                            }
                            ActionTile(title: "Doctor", icon: "cross.case", subtitle: "运行 claude doctor", actionText: "检查") {
                                model.capture("Doctor", [vmClaude, "doctor"])
                            }
                            if let statusCommand = LauncherConfig.statusCommand {
                                ActionTile(title: "启动器状态", icon: "network", subtitle: "配置的自定义启动器状态", actionText: "检查") {
                                    model.capture("启动器状态", [vmRun] + statusCommand)
                                }
                            }
                        }
                        .disabled(model.running)
                        .opacity(model.running ? 0.55 : 1)
                    }

                    SectionCard("虚拟机", icon: "server.rack") {
                        VStack(alignment: .leading, spacing: 8) {
                            ActionTile(title: "VM Shell", icon: "terminal", subtitle: "打开 VM 内交互 shell", actionText: "打开") {
                                model.launch("\(vmRun) /bin/zsh -l")
                            }
                            if let restartCommand = LauncherConfig.restartCommand {
                                ActionTile(title: "重启启动器", icon: "arrow.clockwise.circle", tint: Theme.orange, subtitle: "重启配置的启动器后台服务", actionText: "重启") {
                                    let quoted = ([vmRun] + restartCommand).map(shellQuote).joined(separator: " ")
                                    model.launch(quoted)
                                }
                            }
                            ActionTile(title: "修复连接", icon: "wrench.and.screwdriver", tint: Theme.orange, subtitle: "挂起并恢复虚拟机，修复 prlctl 通道（会中断运行中的终端会话）", actionText: "修复") {
                                model.capture("修复连接", ["-c", "/usr/local/bin/prlctl suspend macOS >/dev/null 2>&1; /usr/local/bin/prlctl start macOS"])
                            }
                        }
                        .disabled(model.running)
                        .opacity(model.running ? 0.55 : 1)
                    }

                    SectionCard("会话与电源", icon: "moon.zzz") {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("会话运行时防止屏幕睡眠", isOn: $keepAwake)
                                .toggleStyle(.switch)
                                .font(.system(size: 11.5, weight: .medium))
                            Text("电脑睡眠再唤醒后，Parallels Tools 的 prlctl 通道可能失效，面板会连不上虚拟机。打开后，只要还有 CLI 会话在运行，宿主机的显示器和系统就不会因空闲而睡眠（合盖仍会睡眠）。")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    SectionCard("一次性提问（-p）", icon: "text.bubble") {
                        HStack(spacing: 8) {
                            TextField("输入提示词，回车发送", text: $model.prompt)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(Theme.separator, lineWidth: 1)
                                )
                                .onSubmit { model.sendPrompt() }
                            Button("发送") { model.sendPrompt() }
                                .buttonStyle(PrimaryButtonStyle())
                                .disabled(model.running || model.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    SectionCard("在 VM 中运行命令", icon: "terminal") {
                        HStack(spacing: 8) {
                            TextField("例如 claude --version / ls ~", text: $model.vmCommand)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(Theme.separator, lineWidth: 1)
                                )
                                .onSubmit { model.runVMCommand() }
                            Button("运行") { model.runVMCommand() }
                                .buttonStyle(QuietButtonStyle())
                                .disabled(model.running || model.vmCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    SectionCard("输出", icon: "doc.plaintext") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(model.running ? Theme.orange : Theme.green)
                                    .frame(width: 7, height: 7)
                                Text(model.running ? "运行中…" : "就绪")
                                    .font(.system(size: 11, weight: .medium))
                                Text(model.lastAction)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("复制") { model.copyOutput() }
                                    .buttonStyle(QuietButtonStyle())
                                Button("清空") { model.output = "" }
                                    .buttonStyle(QuietButtonStyle())
                            }

                            ScrollView {
                                Text(model.output.isEmpty ? "点击上方按钮开始。\n输出会显示在这里。" : model.output)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(model.output.isEmpty ? Color.secondary : Color.primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .frame(minHeight: 210)
                            .background(Theme.consoleBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Theme.consoleBorder, lineWidth: 1)
                            )
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private func stripANSI(_ input: String) -> String {
    let scalars = Array(input.unicodeScalars)
    var out = String.UnicodeScalarView()
    var i = 0
    while i < scalars.count {
        let u = scalars[i]
        if u.value == 0x1B {
            i += 1
            guard i < scalars.count else { break }
            let n = scalars[i]
            if n == "[" {
                i += 1
                while i < scalars.count {
                    let c = scalars[i]
                    i += 1
                    if c.value >= 0x40 && c.value <= 0x7E { break }
                }
            } else if n == "]" || n == "P" || n == "^" || n == "_" {
                i += 1
                while i < scalars.count {
                    let c = scalars[i]
                    if c.value == 0x07 { i += 1; break }
                    if c.value == 0x1B, i + 1 < scalars.count, scalars[i + 1] == "\\" {
                        i += 2
                        break
                    }
                    i += 1
                }
            } else if n == "(" || n == ")" || n == "*" || n == "+" {
                i = min(i + 2, scalars.count)
            } else {
                i += 1
            }
        } else if u.value == 0x0D {
            if i + 1 < scalars.count, scalars[i + 1].value == 0x0A {
                i += 1
            } else {
                out.append("\n")
                i += 1
            }
        } else if u.value == 0x0A || u.value == 0x09 || u.value >= 0x20 {
            out.append(u)
            i += 1
        } else {
            i += 1
        }
    }
    var s = String(out)
    s = s.replacingOccurrences(of: "^D", with: "")
    s = s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    return s
}
