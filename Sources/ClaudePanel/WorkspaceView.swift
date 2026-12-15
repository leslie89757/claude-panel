import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct WorkspaceFocusedKey: FocusedValueKey {
    typealias Value = WorkspaceModel
}

extension FocusedValues {
    var workspace: WorkspaceModel? {
        get { self[WorkspaceFocusedKey.self] }
        set { self[WorkspaceFocusedKey.self] = newValue }
    }
}

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    var windowHost: WorkspaceWindowHost? = nil
    var windowed: Bool = false
    var allowsTabWindows = true
    var returnToWorkspace: (() -> Void)? = nil
    @State private var closeTabID: UUID?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Rectangle().fill(Theme.separator).frame(height: 1)
            ZStack {
                ForEach(model.tabs) { tab in
                    LayoutView(model: model, node: tab.root)
                        .id(tab.id)
                        .opacity(tab.id == model.selectedTabID ? 1 : 0)
                        .allowsHitTesting(tab.id == model.selectedTabID)
                        .zIndex(tab.id == model.selectedTabID ? 1 : 0)
                        .accessibilityHidden(tab.id != model.selectedTabID)
                }
            }
        }
        .background(Theme.contentBackground)
        .focusedSceneValue(\.workspace, model)
        .onAppear {
            model.focusSelectedTerminal()
            for delay in [0.3, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    model.forceVisibleTerminalRepaints()
                }
            }
        }
        .onChange(of: model.selectedTabID) { _, _ in
            model.focusSelectedTerminal()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.saveNow()
        }
        .onDisappear { model.saveNow() }
        .confirmationDialog(
            "关闭标签页？",
            isPresented: Binding(
                get: { closeTabID != nil },
                set: { if !$0 { closeTabID = nil } }
            )
        ) {
            Button("终止会话并关闭", role: .destructive) {
                if let id = closeTabID { model.closeTab(id) }
                closeTabID = nil
            }
            Button("取消", role: .cancel) { closeTabID = nil }
        } message: {
            Text("该标签页中有正在运行的 Claude 会话。")
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { tab in
                        WorkspaceTabChip(
                            title: tab.title,
                            selected: tab.id == model.selectedTabID,
                            closable: model.tabs.count > 1,
                            running: model.tabHasRunningSessions(tab.id),
                            select: { model.selectTab(tab.id) },
                            close: {
                                if model.tabHasRunningSessions(tab.id) {
                                    closeTabID = tab.id
                                } else {
                                    model.closeTab(tab.id)
                                }
                            },
                            windowize: {
                                TabWindowCenter.shared.open(from: model, tabID: tab.id)
                            },
                            canWindowize: allowsTabWindows
                        )
                    }
                }
                .padding(.vertical, 1)
            }

            HeaderIconButton(systemName: "plus", help: "新标签页（⌘T）") {
                model.newTab()
            }
            HeaderIconButton(systemName: "macwindow.badge.plus", help: "新建面板窗口（⌘N）") {
                openWindow(id: "panel")
            }

            Spacer(minLength: 4)

            if let windowHost {
                HeaderIconButton(
                    systemName: windowed ? "rectangle.portrait.and.arrow.right" : "macwindow.on.rectangle",
                    help: windowed ? "收回主窗口" : "将工作区放到独立窗口"
                ) {
                    if windowed {
                        windowHost.close()
                    } else {
                        windowHost.open(model: model)
                    }
                }
            }

            if let returnToWorkspace {
                Button(action: returnToWorkspace) {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text("收回工作区")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("把这个标签页移回主工作区")
            }

            HStack(spacing: 5) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)
                Text("VM Claude")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.04), in: Capsule())
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Theme.contentBackground)
    }
}

struct WorkspaceTabChip: View {
    let title: String
    let selected: Bool
    let closable: Bool
    let running: Bool
    let select: () -> Void
    let close: () -> Void
    let windowize: () -> Void
    var canWindowize = true
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(running ? Theme.green : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)
                .shadow(color: running ? Theme.green.opacity(0.5) : .clear, radius: 2)

            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 170)

            if canWindowize && (hovering || selected) {
                Button(action: windowize) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("在独立窗口中打开")
            }

            if closable && (hovering || selected) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .contextMenu {
            if canWindowize {
                Button("在独立窗口中打开") { windowize() }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    selected
                        ? Theme.accent.opacity(0.14)
                        : (hovering ? Color.primary.opacity(0.05) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(selected ? Theme.accent.opacity(0.25) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

struct LayoutView: View {
    @ObservedObject var model: WorkspaceModel
    let node: PaneNode

    var body: some View {
        switch node.kind {
        case .pane:
            SessionPaneView(
                model: model,
                paneID: node.id,
                config: node.config ?? PaneConfig()
            )
            .id(node.id)

        case .split:
            if let axis = node.axis, let first = node.first, let second = node.second {
                if axis == .horizontal {
                    HSplitView {
                        LayoutView(model: model, node: first)
                            .frame(minWidth: 320, minHeight: 220)
                        LayoutView(model: model, node: second)
                            .frame(minWidth: 320, minHeight: 220)
                    }
                } else {
                    VSplitView {
                        LayoutView(model: model, node: first)
                            .frame(minWidth: 320, minHeight: 220)
                        LayoutView(model: model, node: second)
                            .frame(minWidth: 320, minHeight: 220)
                    }
                }
            }
        }
    }
}

struct PaneDropZone: Equatable {
    let axis: SplitAxis
    let before: Bool
}

private struct FolderPreviewItem: Identifiable {
    let id: String
    let name: String
    let isDirectory: Bool
}

private struct FolderPreview {
    let name: String
    let hostPath: String?
    let vmPath: String
    let items: [FolderPreviewItem]
    let itemCount: Int?
    let gitBranch: String?
}

struct PaneDropDelegate: DropDelegate {
    let targetID: UUID
    let model: WorkspaceModel
    let size: CGSize
    let onZone: (PaneDropZone?) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        if info.hasItemsConforming(to: [.fileURL]) {
            return false
        }
        return info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        if info.hasItemsConforming(to: [.fileURL]) {
            onZone(nil)
            return
        }
        onZone(zone(for: info.location))
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if info.hasItemsConforming(to: [.fileURL]) {
            onZone(nil)
            return nil
        }
        onZone(zone(for: info.location))
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        onZone(nil)
    }

    func performDrop(info: DropInfo) -> Bool {
        let zone = zone(for: info.location)
        onZone(nil)
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String,
                  text.hasPrefix("pane:"),
                  let source = UUID(uuidString: String(text.dropFirst(5)))
            else { return }
            DispatchQueue.main.async {
                model.movePane(source, onto: targetID, axis: zone.axis, before: zone.before)
            }
        }
        return true
    }

    private func zone(for location: CGPoint) -> PaneDropZone {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let dx = location.x / width - 0.5
        let dy = location.y / height - 0.5
        if abs(dx) >= abs(dy) {
            return PaneDropZone(axis: .horizontal, before: dx < 0)
        }
        return PaneDropZone(axis: .vertical, before: dy < 0)
    }
}

struct SessionPaneView: View {
    @ObservedObject var model: WorkspaceModel
    let paneID: UUID
    @StateObject private var session: VMTerminalSession
    @State private var cwd: String
    @State private var resumeID: String
    @State private var skipPermissions: Bool
    @State private var confirmClose = false
    @State private var focusMonitor: Any?
    @State private var showFind = false
    @State private var findText = ""
    @State private var findMatches: [Int] = []
    @State private var findLineCount = 0
    @State private var findIndex = -1
    @State private var findHasMatches = false
    @State private var findStatus = ""
    @FocusState private var findFocused: Bool
    @State private var dropZone: PaneDropZone?
    @State private var paneSize: CGSize = .zero
    @State private var isFolderDropTargeted = false
    @State private var folderDropError: String?
    @State private var folderPreview: FolderPreview?
    @State private var previewToken = UUID()
    @State private var previewDebounce: DispatchWorkItem?

    init(model: WorkspaceModel, paneID: UUID, config: PaneConfig) {
        self.model = model
        self.paneID = paneID
        _session = StateObject(wrappedValue: model.session(for: paneID))
        _cwd = State(initialValue: config.cwd)
        _resumeID = State(initialValue: config.resumeID)
        _skipPermissions = State(initialValue: config.skipPermissions)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showFind && session.everStarted {
                findBar
                Divider()
            }
            if session.running, let prefill = model.prefill(for: paneID) {
                prefillBar(prefill)
                Divider()
            }
            if session.everStarted {
                TerminalRepresentable(session: session)
                    .onAppear {
                        scheduleRedraw()
                        if session.running && model.focusedPaneID == paneID {
                            DispatchQueue.main.async {
                                session.terminalView.window?.makeFirstResponder(session.terminalView)
                            }
                        }
                    }
            } else {
                configView
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { paneSize = geo.size }
                    .onChange(of: geo.size) { _, newValue in paneSize = newValue }
            }
        )
        .onDrop(
            of: [.text],
            delegate: PaneDropDelegate(
                targetID: paneID,
                model: model,
                size: paneSize,
                onZone: { dropZone = $0 }
            )
        )
        .overlay(
            Rectangle()
                .stroke(
                    model.focusedPaneID == paneID ? Theme.accent.opacity(0.45) : Color.clear,
                    lineWidth: 1.5
                )
        )
        .overlay {
            if let zone = dropZone {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Theme.accent.opacity(0.16))
                        .frame(
                            width: zone.axis == .horizontal ? geo.size.width / 2 : geo.size.width,
                            height: zone.axis == .horizontal ? geo.size.height : geo.size.height / 2
                        )
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: dropAlignment(zone)
                        )
                        .allowsHitTesting(false)
                }
            }
        }
        .onAppear {
            installFocusMonitor()
        }
        .onDisappear {
            removeFocusMonitor()
        }
        .onReceive(model.$findRequest.compactMap { $0 }) { request in
            guard request.paneID == paneID, session.everStarted else { return }
            showFind = true
            DispatchQueue.main.async { findFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow,
                  window === session.terminalView.window,
                  session.running,
                  model.focusedPaneID == paneID else { return }
            DispatchQueue.main.async {
                window.makeFirstResponder(session.terminalView)
            }
        }
        .onChange(of: session.running) { _, running in
            if running { scheduleRedraw() }
        }
        .onChange(of: session.everStarted) { _, started in
            if started { scheduleRedraw() }
        }
        .onChange(of: isFolderDropTargeted) { _, targeted in
            if targeted { dropZone = nil }
        }
        .confirmationDialog(
            "关闭这个面板？",
            isPresented: $confirmClose
        ) {
            Button("终止会话并关闭", role: .destructive) {
                model.close(paneID: paneID)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("该面板中的 Claude 会话将被终止。")
        }
    }

    private var statusColor: Color {
        if session.launchStalled { return Theme.orange }
        if session.running { return Theme.green }
        return session.everStarted ? Theme.orange : .secondary
    }

    private var statusText: String {
        if session.launchStalled { return "虚拟机无响应" }
        if session.running { return "运行中" }
        return session.everStarted ? "已结束" : "未启动"
    }

    private var statusHelp: String {
        if session.launchStalled {
            return "30 秒内没有收到虚拟机输出：Parallels Tools 可能卡死。请在 Parallels 中重启 macOS 虚拟机，然后关闭并重新开始这个面板。"
        }
        return session.status
    }

    private func menuIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 26)
            .contentShape(Rectangle())
    }

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(statusColor.opacity(0.16)).frame(width: 16, height: 16)
                Circle().fill(statusColor).frame(width: 6.5, height: 6.5)
                    .shadow(color: session.running ? statusColor.opacity(0.6) : .clear, radius: 3)
            }

            Text(model.paneTitle(paneID))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .help("拖动到另一个面板：左右或上下分屏")
                .onDrag { NSItemProvider(object: "pane:\(paneID.uuidString)" as NSString) }

            Spacer(minLength: 6)

            Text("\(session.cols)×\(session.rows)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)

            if session.everStarted {
                Text(statusText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.10), in: Capsule())
                    .help(statusHelp)

                HeaderIconButton(systemName: "magnifyingglass", help: "查找终端内容（⌘F）") {
                    toggleFind()
                }
            }

            if session.running {
                Menu {
                    Button("/status") { session.sendText("/status\r") }
                    Button("/mcp") { session.sendText("/mcp\r") }
                    Divider()
                    Button("/exit") { session.sendText("/exit\r") }
                    Divider()
                    Button("向右分屏") { model.split(paneID: paneID, axis: .horizontal) }
                    Button("向下分屏") { model.split(paneID: paneID, axis: .vertical) }
                } label: {
                    menuIcon("ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                HeaderIconButton(systemName: "xmark", help: "关闭面板") {
                    confirmClose = true
                }
            } else if session.everStarted {
                HeaderIconButton(systemName: "arrow.clockwise", help: "重新开始") {
                    startNew()
                }
                HeaderIconButton(systemName: "xmark", help: "关闭面板") {
                    model.close(paneID: paneID)
                }
            } else {
                Menu {
                    Button("向右分屏") { model.split(paneID: paneID, axis: .horizontal) }
                    Button("向下分屏") { model.split(paneID: paneID, axis: .vertical) }
                } label: {
                    menuIcon("rectangle.split.2x1")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                HeaderIconButton(systemName: "xmark", help: "关闭面板") {
                    model.close(paneID: paneID)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Theme.contentBackground)
        .contentShape(Rectangle())
        .onTapGesture {
            model.focus(paneID)
            if session.running {
                session.terminalView.window?.makeFirstResponder(session.terminalView)
            }
        }
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("查找终端内容", text: $findText)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Theme.separator, lineWidth: 1)
                )
                .frame(maxWidth: 260)
                .focused($findFocused)
                .onSubmit { runFind(forward: true) }
                .onChange(of: findText) { _, _ in
                    findIndex = -1
                    findHasMatches = false
                    findStatus = ""
                }
            Text(findStatus)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HeaderIconButton(systemName: "chevron.up", help: "上一个匹配") {
                runFind(forward: false)
            }
            .disabled(!findHasMatches)
            HeaderIconButton(systemName: "chevron.down", help: "下一个匹配") {
                runFind(forward: true)
            }
            .disabled(!findHasMatches)
            Spacer()
            Button("完成") {
                showFind = false
                findFocused = false
            }
            .buttonStyle(LinkButtonStyle())
            .font(.system(size: 11))
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Theme.contentBackground)
    }

    private func prefillBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.cursor")
                .font(.system(size: 10))
                .foregroundStyle(Theme.accent)
            Text("已从节点分叉，原提问：")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(firstLine(text, limit: 46))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("填入输入框") {
                session.sendPaste(text)
                model.clearPrefill(for: paneID)
                DispatchQueue.main.async {
                    session.terminalView.window?.makeFirstResponder(session.terminalView)
                }
            }
            .buttonStyle(QuietButtonStyle())
            Button("忽略") {
                model.clearPrefill(for: paneID)
            }
            .buttonStyle(LinkButtonStyle())
            .font(.system(size: 10))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Theme.accent.opacity(0.06))
    }

    private func scheduleRedraw() {
        for delay in [0.2, 0.7, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                session.terminalView.terminal.updateFullScreen()
                session.terminalView.needsDisplay = true
            }
        }
    }

    private func firstLine(_ text: String, limit: Int) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? text
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    private func toggleFind() {
        if showFind {
            showFind = false
            findFocused = false
        } else {
            showFind = true
            findIndex = -1
            findHasMatches = false
            findStatus = ""
            DispatchQueue.main.async { findFocused = true }
        }
    }

    private func runFind(forward: Bool) {
        let term = findText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, let terminal = session.terminalView.terminal else {
            findHasMatches = false
            findStatus = ""
            return
        }
        let text = String(decoding: terminal.getBufferAsData(), as: UTF8.self)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        findLineCount = lines.count
        findMatches = lines.enumerated().compactMap { row, line in
            line.range(of: term, options: .caseInsensitive) != nil ? row : nil
        }
        guard !findMatches.isEmpty else {
            findHasMatches = false
            findIndex = -1
            findStatus = "无匹配"
            return
        }
        findHasMatches = true
        if forward {
            findIndex = findIndex < 0 ? 0 : (findIndex + 1) % findMatches.count
        } else {
            findIndex = findIndex <= 0 ? findMatches.count - 1 : findIndex - 1
        }
        scrollToMatch()
        findStatus = "第 \(findIndex + 1)/\(findMatches.count) 个匹配"
    }

    private func scrollToMatch() {
        guard findIndex >= 0, findIndex < findMatches.count,
              let terminal = session.terminalView.terminal else { return }
        let rows = max(terminal.rows, 1)
        let maxScroll = max(0, findLineCount - rows)
        let target = min(max(findMatches[findIndex] - rows / 2, 0), maxScroll)
        let position = maxScroll == 0 ? 0 : Double(target) / Double(maxScroll)
        session.terminalView.scroll(toPosition: position)
    }

    private func dropAlignment(_ zone: PaneDropZone) -> Alignment {
        switch (zone.axis, zone.before) {
        case (.horizontal, true): return .leading
        case (.horizontal, false): return .trailing
        case (.vertical, true): return .top
        case (.vertical, false): return .bottom
        }
    }

    private var configView: some View {
        VStack(spacing: 20) {
            AppMark(size: 56)

            VStack(spacing: 6) {
                Text("启动 Claude 会话")
                    .font(Theme.displayFont(28))
                Text("通过配置的 VM 启动器（默认 claude）在虚拟机中运行，使用现有的登录与代理配置。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("工作目录")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)

                    folderDropCard

                    if let folderDropError {
                        Text(folderDropError)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                LabeledField(label: "VM 路径（自动生成，可手动修改）", text: $cwd)
                LabeledField(label: "恢复会话 ID（可选）", text: $resumeID)
                Toggle("跳过权限（--dangerously-skip-permissions）", isOn: $skipPermissions)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
            }
            .padding(20)
            .frame(maxWidth: 480)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous)
                    .fill(Theme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous)
                    .stroke(Theme.separator, lineWidth: 1)
            )
            .shadow(color: Theme.cardShadow, radius: 14, y: 4)
            .onDrop(of: [UTType.fileURL], isTargeted: $isFolderDropTargeted) { providers in
                handleFolderDrop(providers)
            }

            HStack(spacing: 8) {
                Button("新会话") { startNew() }
                    .buttonStyle(PrimaryButtonStyle())
                Button("恢复") { resume() }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(resumeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("继续最近") { continueLast() }
                    .buttonStyle(QuietButtonStyle())
            }

            Text("⌘T 新建标签 · ⌘D 向右分屏 · ⇧⌘D 向下分屏")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentBackground)
        .onAppear { refreshFolderPreview() }
        .onChange(of: cwd) { _, _ in
            folderDropError = nil
            scheduleFolderPreviewRefresh()
        }
        .onDisappear { previewDebounce?.cancel() }
    }

    private var folderDropCard: some View {
        Group {
            if let folderPreview {
                selectedFolderCard(folderPreview)
            } else {
                emptyFolderCard
            }
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isFolderDropTargeted
                        ? Theme.accent.opacity(0.08)
                        : Color.primary.opacity(0.025)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isFolderDropTargeted ? Theme.accent : Theme.separator,
                    style: StrokeStyle(
                        lineWidth: isFolderDropTargeted ? 2 : 1,
                        dash: isFolderDropTargeted ? [7, 5] : []
                    )
                )
        )
        .animation(.easeOut(duration: 0.15), value: isFolderDropTargeted)
    }

    private var emptyFolderCard: some View {
        Button(action: chooseFolder) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent.opacity(0.10))
                        .frame(width: 42, height: 42)
                    Image(systemName: isFolderDropTargeted ? "arrow.down.circle.fill" : "folder.badge.plus")
                        .font(.system(size: 19))
                        .foregroundStyle(Theme.accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(isFolderDropTargeted ? "松开以使用此文件夹" : "拖入项目文件夹")
                        .font(.system(size: 12, weight: .semibold))
                    Text("或点击选择；自动转换为 VM 共享路径")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectedFolderCard(_ preview: FolderPreview) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: preview.hostPath ?? preview.vmPath))
                    .resizable()
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(preview.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if let branch = preview.gitBranch {
                            Badge(text: branch, color: Theme.accent, icon: "arrow.triangle.branch")
                        }
                        if let count = preview.itemCount {
                            Badge(text: "\(count) 项")
                        }
                        if preview.hostPath == nil {
                            Badge(text: "VM 本机", color: Theme.orange)
                        }
                    }

                    if let host = preview.hostPath {
                        Text(host)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Text(preview.vmPath)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 4) {
                    Button("更换") { chooseFolder() }
                        .buttonStyle(QuietButtonStyle())
                    if let host = preview.hostPath {
                        Button("Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([
                                URL(fileURLWithPath: host)
                            ])
                        }
                        .buttonStyle(LinkButtonStyle())
                        .font(.system(size: 9.5))
                    }
                }
            }

            if !preview.items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(preview.items) { item in
                            HStack(spacing: 4) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.id))
                                    .resizable()
                                    .frame(width: 13, height: 13)
                                Text(item.name)
                                    .font(.system(size: 9.5))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.045), in: Capsule())
                        }
                    }
                }
            }

            if isFolderDropTargeted {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 10))
                    Text("松开以使用此文件夹")
                        .font(.system(size: 9.5, weight: .medium))
                }
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(12)
    }

    private func scheduleFolderPreviewRefresh() {
        previewDebounce?.cancel()
        let item = DispatchWorkItem { refreshFolderPreview() }
        previewDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func refreshFolderPreview() {
        let token = UUID()
        previewToken = token
        let vmPath = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !vmPath.isEmpty else {
            folderPreview = nil
            return
        }

        let fallbackName = (vmPath as NSString).lastPathComponent
        guard let hostPath = VMPathMapper.hostPath(forVMPath: vmPath) else {
            folderPreview = FolderPreview(
                name: fallbackName.isEmpty ? vmPath : fallbackName,
                hostPath: nil,
                vmPath: vmPath,
                items: [],
                itemCount: nil,
                gitBranch: nil
            )
            return
        }

        let url = URL(fileURLWithPath: hostPath)
        DispatchQueue.global(qos: .userInitiated).async {
            let keys: Set<URLResourceKey> = [.isDirectoryKey]
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )) ?? []

            let sorted = contents.sorted { lhs, rhs in
                let leftDir = (try? lhs.resourceValues(forKeys: keys).isDirectory) ?? false
                let rightDir = (try? rhs.resourceValues(forKeys: keys).isDirectory) ?? false
                if leftDir != rightDir { return leftDir && !rightDir }
                return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent)
                    == .orderedAscending
            }

            let items = sorted.prefix(8).map { itemURL in
                FolderPreviewItem(
                    id: itemURL.path,
                    name: itemURL.lastPathComponent,
                    isDirectory: (try? itemURL.resourceValues(forKeys: keys).isDirectory) ?? false
                )
            }
            let branch = Self.gitBranch(at: url)

            DispatchQueue.main.async {
                guard self.previewToken == token else { return }
                self.folderPreview = FolderPreview(
                    name: url.lastPathComponent,
                    hostPath: hostPath,
                    vmPath: vmPath,
                    items: Array(items),
                    itemCount: sorted.count,
                    gitBranch: branch
                )
            }
        }
    }

    private static func gitBranch(at url: URL) -> String? {
        let dotGit = url.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else {
            return nil
        }

        var gitDirectory = dotGit
        if !isDirectory.boolValue {
            guard let raw = try? String(contentsOf: dotGit, encoding: .utf8) else { return nil }
            let firstLine = raw
                .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                .first.map(String.init) ?? ""
            guard firstLine.hasPrefix("gitdir: ") else { return nil }
            let target = String(firstLine.dropFirst("gitdir: ".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            gitDirectory = URL(fileURLWithPath: target, relativeTo: url).standardizedFileURL
        }

        guard let head = try? String(
            contentsOf: gitDirectory.appendingPathComponent("HEAD"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if head.hasPrefix("ref: refs/heads/") {
            return String(head.dropFirst("ref: refs/heads/".count))
        }
        return String(head.prefix(7))
    }

    private func handleFolderDrop(_ providers: [NSItemProvider]) -> Bool {
        dropZone = nil
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else { return false }

        provider.loadItem(
            forTypeIdentifier: UTType.fileURL.identifier,
            options: nil
        ) { item, _ in
            var url: URL?
            if let value = item as? URL {
                url = value
            } else if let value = item as? NSURL {
                url = value as URL
            } else if let data = item as? Data {
                if let value = URL(dataRepresentation: data, relativeTo: nil) {
                    url = value
                } else if let text = String(data: data, encoding: .utf8),
                          let value = URL(string: text) {
                    url = value
                }
            } else if let text = item as? String {
                url = URL(string: text)
            }

            guard let url,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return }

            DispatchQueue.main.async {
                applyDroppedFolder(url)
            }
        }
        return true
    }

    private func applyDroppedFolder(_ url: URL) {
        dropZone = nil
        guard let mapped = VMPathMapper.vmPath(for: url) else {
            folderDropError = "该文件夹不在 Parallels 共享目录中（或是指向共享目录外的符号链接），VM 无法访问。请拖入主目录下的真实文件夹，或手动填写 VM 路径。"
            return
        }
        cwd = mapped
        folderDropError = nil
        persistConfig()
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "使用此文件夹"
        panel.message = "选择主目录下的项目文件夹，面板会转换为 VM 共享路径"
        if panel.runModal() == .OK, let url = panel.url {
            applyDroppedFolder(url)
        }
    }

    private func installFocusMonitor() {
        guard focusMonitor == nil else { return }
        focusMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let window = session.terminalView.window, event.window === window {
                let point = session.terminalView.convert(event.locationInWindow, from: nil)
                if session.terminalView.bounds.contains(point) {
                    model.focus(paneID)
                    window.makeFirstResponder(session.terminalView)
                }
            }
            return event
        }
    }

    private func removeFocusMonitor() {
        if let monitor = focusMonitor {
            NSEvent.removeMonitor(monitor)
        }
        focusMonitor = nil
    }

    private func persistConfig() {
        model.updateConfig(
            PaneConfig(cwd: cwd, resumeID: resumeID, skipPermissions: skipPermissions),
            for: paneID
        )
    }

    private func startNew() {
        resumeID = ""
        persistConfig()
        model.focus(paneID)
        session.startNew(cwd: cwd, skipPermissions: skipPermissions)
    }

    private func resume() {
        let sid = resumeID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty else { return }
        persistConfig()
        model.focus(paneID)
        session.resume(id: sid, cwd: cwd, skipPermissions: skipPermissions)
    }

    private func continueLast() {
        resumeID = ""
        persistConfig()
        model.focus(paneID)
        session.continueLast(cwd: cwd, skipPermissions: skipPermissions)
    }
}

struct WorkspaceCommands: Commands {
    @FocusedValue(\.workspace) private var workspace
    @Environment(\.openWindow) private var openWindow

    private var activeWorkspace: WorkspaceModel? {
        workspace ?? WorkspaceModel.primary
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建面板窗口") {
                openWindow(id: "panel")
            }
            .keyboardShortcut("n", modifiers: .command)

            Divider()

            Button("新标签页") {
                activeWorkspace?.newTab()
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(activeWorkspace == nil)

            Button("关闭当前面板") {
                activeWorkspace?.closeFocusedPane()
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
            .disabled(activeWorkspace == nil)

            Divider()

            Button("向右分屏") {
                activeWorkspace?.splitFocused(axis: .horizontal)
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(activeWorkspace == nil)

            Button("向下分屏") {
                activeWorkspace?.splitFocused(axis: .vertical)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(activeWorkspace == nil)
        }

        CommandMenu("终端") {
            Button("查找…") {
                activeWorkspace?.requestFind()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(activeWorkspace == nil)

            Button("向上翻页") {
                activeWorkspace?.scrollFocusedTerminal(up: true)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(activeWorkspace == nil)

            Button("向下翻页") {
                activeWorkspace?.scrollFocusedTerminal(up: false)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(activeWorkspace == nil)
        }

        CommandMenu("标签页") {
            Button("在独立窗口中打开当前标签页") {
                if let model = activeWorkspace {
                    TabWindowCenter.shared.open(from: model, tabID: model.selectedTabID)
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(activeWorkspace == nil)

            Divider()

            ForEach(1...9, id: \.self) { index in
                Button("标签页 \(index)") {
                    activeWorkspace?.selectTab(index: index)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index))), modifiers: .command)
                .disabled(activeWorkspace == nil)
            }
        }
    }
}
