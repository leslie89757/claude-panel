import SwiftUI
import AppKit
import UniformTypeIdentifiers

private struct ExternalSend: Identifiable {
    let id = UUID()
    let session: SessionSummary
    let text: String
}

private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { onChange(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onChange(nsView.window) }
    }
}

private final class WindowRef {
    weak var value: NSWindow?
}

private struct SessionStatusChip: View {
    let icon: String
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .contentShape(Rectangle())
    }
}

struct ManagementView: View {
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var model: ManagementModel
    var windowHost: WorkspaceWindowHost?
    let switchToWorkspace: () -> Void

    @State private var composerText = ""
    @State private var composerNote: String?
    @State private var composerAttachments: [PreparedAttachment] = []
    @State private var windowRef = WindowRef()
    @State private var pasteMonitor: Any?
    @State private var externalCLISession: SessionSummary?
    @State private var externalSend: ExternalSend?
    @AppStorage("conversationFontScale") private var conversationFontScale = 1.0
    @AppStorage("conversationMaxWidth") private var conversationMaxWidth = 1200.0
    @AppStorage("conversationDensity") private var conversationDensity = "comfortable"
    @AppStorage("showToolCalls") private var showToolCalls = true

    @State private var showAddProject = false
    @State private var addPath = ""
    @State private var addError: String?
    @State private var forkWizardNode: TimelineNode?
    @State private var showDeleteConfirm = false
    @State private var showCapabilities = false
    @State private var actionError: String?
    @State private var gitStatusText: String?
    @State private var gitStatusTitle = ""
    @State private var showSearchResults = false
    @State private var aliasSheetSession: SessionSummary?
    @State private var aliasText = ""
    @State private var worktreeSession: SessionSummary?
    @State private var worktreeRepo = ""
    @State private var worktreeBranch = ""
    @State private var worktreePath = ""
    @State private var worktreeError: String?
    @State private var showWindowConfirm = false
    @State private var pendingWindowSession: SessionSummary?
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var aliasStore = AliasStore.shared

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("会话管理", subtitle: "项目、历史会话与时间线") {
                HStack(spacing: 8) {
                    if let caps = model.capabilities {
                        Button {
                            showCapabilities = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9))
                                Text("Claude \(shortVersion(caps.version))")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(Theme.accent)
                            .background(Theme.accent.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("查看能力详情")

                        Badge(
                            text: caps.flags.canResumeSessionAt ? "精确节点分叉" : "节点分叉向导",
                            color: caps.flags.canResumeSessionAt ? Theme.green : Theme.orange
                        )
                    }

                    if model.loadingProjects || model.loadingCapabilities || model.loadingSessions {
                        ProgressView().controlSize(.small)
                    }

                    HeaderIconButton(systemName: "arrow.clockwise", help: "刷新") {
                        model.refreshProjects()
                        model.reloadCapabilities()
                    }

                    HeaderIconButton(systemName: "text.magnifyingglass", help: "在 transcript 内容中全文搜索") {
                        runFullTextSearch()
                    }
                    .disabled(model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        addError = nil
                        showAddProject = true
                    } label: {
                        Label("添加项目", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }

            if let error = model.error {
                errorBanner(error)
            }

            Rectangle().fill(Theme.separator).frame(height: 1)

            detailPane
                .frame(minWidth: 360, maxWidth: .infinity)
        }
        .background(Theme.contentBackground)
        .background(WindowReader { windowRef.value = $0 })
        .onAppear {
            if model.projects.isEmpty {
                model.refreshProjects()
            }
            model.loadCapabilities()
            model.screenProvider = { sessionID in
                WorkspaceModel.allTerminalSession(forSessionID: sessionID)?.screenSnapshot()
            }
            model.generatingProvider = { sessionID in
                WorkspaceModel.allTerminalSession(forSessionID: sessionID)?.screenIsGenerating() ?? false
            }
            model.statusProvider = { sessionID in
                WorkspaceModel.allTerminalStatus(forSessionID: sessionID)
            }
            model.resumeLiveIfNeeded()
            model.startStatusUpdates()
            installPasteMonitor()
        }
        .onDisappear {
            model.stopLiveUpdates(clear: false)
            model.stopStatusUpdates()
            removePasteMonitor()
        }
        .onChange(of: model.selectedSession?.id) { _, _ in
            composerText = ""
            composerNote = nil
            composerAttachments.removeAll()
        }
        .sheet(isPresented: $showAddProject) { addProjectSheet }
        .sheet(item: $forkWizardNode) { node in forkWizardSheet(node) }
        .sheet(isPresented: $showCapabilities) { capabilitiesSheet }
        .sheet(isPresented: Binding(
            get: { gitStatusText != nil },
            set: { if !$0 { gitStatusText = nil } }
        )) {
            VStack(alignment: .leading, spacing: 10) {
                sheetTitle("Git 状态 · \(gitStatusTitle)", icon: "arrow.triangle.branch")
                ScrollView {
                    Text(gitStatusText ?? "")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Spacer()
                    Button("关闭") { gitStatusText = nil }
                        .buttonStyle(QuietButtonStyle())
                }
            }
            .padding(20)
            .frame(width: 600, height: 420)
        }
        .confirmationDialog("删除会话？", isPresented: $showDeleteConfirm) {
            Button("移到 panel-trash", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("transcript 会移到 VM 内的 ~/.claude/panel-trash，可以手动恢复。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("好", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
        .sheet(isPresented: $showSearchResults) {
            searchResultsSheet
        }
        .sheet(item: $aliasSheetSession) { session in
            aliasSheet(session)
        }
        .sheet(item: $worktreeSession) { session in
            worktreeSheet(session)
        }
        .confirmationDialog("会话正在别处运行", isPresented: Binding(
            get: { externalCLISession != nil || externalSend != nil },
            set: { presented in
                if !presented {
                    externalCLISession = nil
                    externalSend = nil
                }
            }
        )) {
            if let session = externalCLISession {
                Button("仍要打开 CLI", role: .destructive) {
                    externalCLISession = nil
                    performOpenCLI(session)
                }
            }
            if let pending = externalSend {
                Button("仍要发送", role: .destructive) {
                    externalSend = nil
                    performSend(pending.session, text: pending.text)
                }
            }
            Button("取消", role: .cancel) {
                externalCLISession = nil
                externalSend = nil
            }
        } message: {
            Text("该会话已在其他终端运行，面板会再启动一个进程；同一会话同时运行可能造成记录冲突。")
        }
        .confirmationDialog("会话正在运行", isPresented: $showWindowConfirm) {
            Button("仍在新窗口打开") {
                if let session = pendingWindowSession {
                    launchSessionWindow(session)
                }
                pendingWindowSession = nil
            }
            Button("取消", role: .cancel) { pendingWindowSession = nil }
        } message: {
            Text("该会话正在运行，新窗口会再启动一个进程；建议先关闭原面板。")
        }
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Theme.orange)
            Text(text)
                .font(.system(size: 10.5))
                .lineLimit(3)
            Spacer()
            if model.vmChannelDown {
                if model.repairingConnection {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("修复中…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button("修复连接") { model.repairVMConnection() }
                        .buttonStyle(LinkButtonStyle())
                        .font(.system(size: 10.5, weight: .semibold))
                }
            }
            Button("重试") { model.retryConnection() }
                .buttonStyle(LinkButtonStyle())
                .font(.system(size: 10.5))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.orange.opacity(0.08))
    }

    private func sheetTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
        }
    }

    // MARK: - Projects

    private var libraryPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("资料库")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("全部") { model.selectProject(nil) }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 10))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.separator).frame(height: 1)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    librarySection("项目", count: model.projects.count)

                    ForEach(model.projects) { project in
                        Button {
                            model.selectProject(project.path)
                        } label: {
                            ProjectRowView(
                                project: project,
                                selected: project.path == model.selectedProjectPath
                            ) {
                                model.toggleFavorite(project.path)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(project.favorite ? "取消收藏" : "收藏") {
                                model.toggleFavorite(project.path)
                            }
                            Button("打开新会话") { openNewSession(project.path) }
                            Button("继续最近会话") { openContinue(project.path) }
                            if let host = project.hostPath {
                                Button("在 Finder 显示") { reveal(host) }
                            }
                            Button("复制路径") { copy(project.path) }
                            Button("Git 状态") { loadGitStatus(project.path) }
                            Divider()
                            Button("从面板移除", role: .destructive) {
                                model.removeProject(project.path)
                            }
                        }
                    }

                    librarySection("会话", count: model.filteredSessions.count)
                    sessionSearchBar

                    ForEach(model.sessionTree) { item in
                        Button {
                            model.selectSession(item.session)
                        } label: {
                            sessionTreeRow(item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("重命名…") {
                                aliasText = aliasStore.alias(for: item.session.id) ?? ""
                                aliasSheetSession = item.session
                            }
                            Button("复制会话 ID") { copy(item.session.id) }
                            if let host = item.session.hostPath {
                                Button("在 Finder 显示") { reveal(host) }
                            }
                            Divider()
                            Button("删除会话", role: .destructive) {
                                model.selectSession(item.session)
                                showDeleteConfirm = true
                            }
                            .disabled(item.session.active == true)
                        }
                        .draggable("session:" + item.session.id)
                        .dropDestination(for: String.self) { tokens, _ in
                            guard let token = tokens.first,
                                  token.hasPrefix("session:") else { return false }
                            let source = String(token.dropFirst("session:".count))
                            return model.moveSession(source, before: item.session.id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
        .background(Theme.cardBackground.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.separator).frame(width: 1)
        }
    }

    private func librarySection(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .textCase(.uppercase)
            Spacer()
            Text("\(count)")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var sessionSearchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            TextField("搜索标题 / 路径 / ID", text: $model.search)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
            if model.fullTextSearching {
                ProgressView().controlSize(.mini)
            }
            HeaderIconButton(systemName: "text.magnifyingglass", help: "在 transcript 内容中全文搜索") {
                runFullTextSearch()
            }
            .disabled(model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 9)
        .padding(.trailing, 3)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    private func sessionTreeRow(_ item: SessionTreeItem) -> some View {
        let session = item.session
        let selected = model.selectedSession?.id == session.id
        let isFork = session.forkParentID != nil
        let title = aliasStore.alias(for: session.id)
            ?? (isFork ? forkRowTitle(session, isOrphan: item.depth == 0) : session.title)

        return HStack(alignment: .top, spacing: 8) {
            if item.childCount > 0 {
                Button {
                    model.toggleForkExpansion(session.id)
                } label: {
                    Image(systemName: model.collapsedForkParents.contains(session.id)
                        ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if item.depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                    .frame(width: 12, height: 26)
            } else {
                Spacer().frame(width: 12)
            }

            ZStack {
                Circle()
                    .fill(
                        session.active == true
                            ? Theme.green.opacity(0.14)
                            : (isFork ? Theme.accent.opacity(0.10) : Color.primary.opacity(0.05))
                    )
                    .frame(width: 24, height: 24)
                Image(systemName: isFork ? "arrow.triangle.branch" : "text.bubble.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(
                        session.active == true
                            ? Theme.green
                            : (isFork ? Theme.accent : Color.secondary)
                    )
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    if item.childCount > 0 {
                        Badge(text: "\(item.childCount) 分叉", color: Theme.accent)
                    }
                    Spacer(minLength: 4)
                    Text(relativeTime(session.updated))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.quaternary)
                        .help("拖动调整顺序")
                }

                if isFork, let prompt = sessionFirstLine(session.forkPrompt, limit: 48) {
                    Text(prompt)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Badge(text: "\(session.messages) 条")
                    if !session.model.isEmpty {
                        Badge(text: shortModel(session.model), color: Theme.accent)
                    }
                    if !session.branch.isEmpty {
                        Badge(text: session.branch, icon: "arrow.triangle.branch")
                    }
                    if session.active == true {
                        Badge(text: "运行中", color: Theme.green, icon: "circle.fill")
                    }
                }
            }
        }
        .padding(.leading, CGFloat(item.depth) * 14)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(selected ? Theme.accent.opacity(0.22) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private func forkRowTitle(_ session: SessionSummary, isOrphan: Bool) -> String {
        var parts = ["分叉"]
        if isOrphan, let parent = session.forkParentTitle, !parent.isEmpty {
            parts.append(parent.count > 16 ? String(parent.prefix(16)) + "…" : parent)
        }
        let time = forkTimeLabel(session.forkCreatedAt)
        if !time.isEmpty {
            parts.append(time)
        }
        return parts.joined(separator: " · ")
    }

    private func forkTimeLabel(_ epoch: Double?) -> String {
        guard let epoch else { return "" }
        let date = Date(timeIntervalSince1970: epoch)
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func sessionFirstLine(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = text.split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailPane: some View {
        if let session = model.selectedSession {
            VStack(spacing: 0) {
                detailHeader(session)
                Rectangle().fill(Theme.separator).frame(height: 1)
                actionBar(session)
                if let node = model.selectedNode {
                    HStack(spacing: 6) {
                        Image(systemName: "scissors")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.accent)
                        Text("分叉点：\(node.text.prefix(80))")
                            .font(.system(size: 10))
                            .lineLimit(1)
                        Spacer()
                        Button("取消选择") { model.selectedNodeID = nil }
                            .buttonStyle(LinkButtonStyle())
                            .font(.system(size: 10))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Theme.accent.opacity(0.06))
                }
                Rectangle().fill(Theme.separator).frame(height: 1)
                timelineView
                Rectangle().fill(Theme.separator).frame(height: 1)
                composerBar(session)
                Rectangle().fill(Theme.separator).frame(height: 1)
                detailFooter(session)
            }
            .inspector(isPresented: $model.artifactsVisible) {
                ArtifactInspector(model: model)
                    .inspectorColumnWidth(min: 250, ideal: 330, max: 460)
            }
            .background(Theme.contentBackground)
        } else {
            EmptyState(
                icon: "sidebar.left",
                title: "从左侧资料库选择会话",
                message: "展开项目即可看到附属会话，选中后在这里查看时间线、继续对话或从任意节点分叉。"
            )
            .background(Theme.contentBackground)
        }
    }

    private func detailHeader(_ session: SessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                Text(detailTitle(session))
                    .font(Theme.displayFont(25))
                    .lineLimit(2)
                if session.forkParentID != nil {
                    Badge(text: "分叉", color: Theme.accent, icon: "arrow.triangle.branch")
                }
                if session.active == true {
                    Badge(text: "运行中", color: Theme.green, icon: "circle.fill")
                }
                Spacer(minLength: 6)
                if windowHost != nil {
                    Button {
                        openCLI(session)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "terminal")
                                .font(.system(size: 10, weight: .semibold))
                            Text("打开 CLI")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                    .help("在独立窗口中打开该会话的 CLI")
                }
            }

            Text(session.id)
                .font(Theme.monoFont(9))
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)

            HStack(spacing: 5) {
                if let cwd = session.cwd {
                    Badge(text: URL(fileURLWithPath: cwd).lastPathComponent, icon: "folder")
                        .help(cwd)
                }
                if !session.branch.isEmpty {
                    Badge(text: session.branch, icon: "arrow.triangle.branch")
                }
                if !session.model.isEmpty {
                    Badge(text: shortModel(session.model), color: Theme.accent)
                }
            }

            if session.forkParentID != nil {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9))
                    Text("分叉自 \(session.forkParentTitle ?? session.title)")
                    let time = forkTimeLabel(session.forkCreatedAt)
                    if !time.isEmpty {
                        Text("· \(time)")
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if let prompt = sessionFirstLine(session.forkPrompt, limit: 80) {
                    Text("分叉点：\(prompt)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private func detailTitle(_ session: SessionSummary) -> String {
        if let alias = aliasStore.alias(for: session.id), !alias.isEmpty {
            return alias
        }
        if session.forkParentID != nil {
            return "分叉 · " + (session.forkParentTitle ?? session.title)
        }
        return session.title
    }

    private func actionBar(_ session: SessionSummary) -> some View {
        HStack(spacing: 8) {
            Button("继续") { resume(session) }
                .buttonStyle(PrimaryButtonStyle())
            Button("末尾分叉") { fork(session) }
                .buttonStyle(QuietButtonStyle())
            Button(nodeForkLabel) { nodeFork(session) }
                .buttonStyle(QuietButtonStyle())
                .disabled(model.selectedNode == nil || model.forkingNodeID != nil)
                .help("先在时间线中点击一条用户提问")

            Button {
                model.toggleArtifacts()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 10, weight: .medium))
                    Text("产物")
                        .font(.system(size: 10.5, weight: .medium))
                    if !model.artifacts.isEmpty {
                        Text("\(model.artifacts.count)")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                    }
                }
            }
            .buttonStyle(QuietButtonStyle())
            .help(model.artifactsVisible ? "收起产物预览" : "显示产物预览")

            Menu {
                Picker("字号", selection: $conversationFontScale) {
                    Text("小").tag(0.9)
                    Text("标准").tag(1.0)
                    Text("大").tag(1.15)
                    Text("特大").tag(1.3)
                }

                Divider()

                Picker("阅读宽度", selection: $conversationMaxWidth) {
                    Text("窄").tag(800.0)
                    Text("标准").tag(1200.0)
                    Text("宽").tag(1400.0)
                    Text("满宽").tag(0.0)
                }

                Picker("密度", selection: $conversationDensity) {
                    Text("舒适").tag("comfortable")
                    Text("紧凑").tag("compact")
                }

                Toggle("显示工具调用", isOn: $showToolCalls)
            } label: {
                Image(systemName: "textformat.size")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("阅读设置")

            Spacer()

            Menu("更多") {
                Button("在新窗口打开") { openSessionWindow(session) }
                Button("重命名…") {
                    aliasText = aliasStore.alias(for: session.id) ?? ""
                    aliasSheetSession = session
                }
                Button("创建隔离 worktree") { prepareWorktree(session) }
                Button("复制会话 ID") { copy(session.id) }
                if let node = model.selectedNode, node.kind == "user" {
                    Button("手动分叉向导…") { forkWizardNode = node }
                }
                if let host = session.hostPath {
                    Button("在 Finder 显示") { reveal(host) }
                }
                Divider()
                Button("删除会话", role: .destructive) { showDeleteConfirm = true }
                    .disabled(session.active == true)
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var nodeForkLabel: String {
        if model.forkingNodeID != nil {
            return "分叉中…"
        }
        if model.capabilities?.flags.canResumeSessionAt == true {
            return "节点分叉"
        }
        return model.selectedNode == nil ? "节点分叉" : "从节点分叉"
    }

    @ViewBuilder
    private var timelineView: some View {
        if model.loadingTimeline && model.displayNodes.isEmpty {
            ProgressView("加载会话…")
                .font(.system(size: 11))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.hasTranscript {
            ConversationView(
                nodes: model.displayNodes,
                selectedNodeID: model.selectedNodeID,
                live: model.live,
                truncated: model.transcriptTruncated,
                streamingText: model.streamingScreen
            ) { node in
                model.selectedNodeID = node.id
            }
            .id(model.selectedSession?.id ?? "")
        } else {
            EmptyState(icon: "text.alignleft", title: "时间线未加载")
        }
    }

    private func composerBar(_ session: SessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !composerAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(composerAttachments) { attachment in
                            HStack(spacing: 5) {
                                if let thumbnail = attachment.thumbnail {
                                    Image(nsImage: thumbnail)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 18, height: 18)
                                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                }
                                Text(attachment.name)
                                    .font(.system(size: 9.5))
                                    .lineLimit(1)
                                    .frame(maxWidth: 150)
                                Button {
                                    composerAttachments.removeAll { $0.id == attachment.id }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Theme.accent.opacity(0.08), in: Capsule())
                        }
                    }
                }
            }

            sessionStatusBar(session)

            HStack(spacing: 8) {
                Image(systemName: "text.cursor")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accent)

                ComposerTextView(text: $composerText) {
                    sendComposer(session)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .frame(minHeight: 30, maxHeight: 68)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                        .fill(Theme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                        .stroke(Theme.separator, lineWidth: 1)
                )

                if let composerNote {
                    Text(composerNote)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Button {
                    addComposerAttachments()
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("粘贴剪贴板中的文件或图片")

                Button("发送") { sendComposer(session) }
                    .buttonStyle(PrimaryButtonStyle())
                    .controlSize(.small)
                    .disabled(
                        composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && composerAttachments.isEmpty
                    )
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Theme.contentBackground)
    }

    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.contains(.command),
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let window = windowRef.value,
                  NSApp.keyWindow === window,
                  window.firstResponder is NSTextView else {
                return event
            }
            let prepared = AttachmentStore.preparePasteboard(NSPasteboard.general)
            guard !prepared.isEmpty else { return event }
            appendAttachments(prepared)
            return nil
        }
    }

    private func removePasteMonitor() {
        if let pasteMonitor {
            NSEvent.removeMonitor(pasteMonitor)
        }
        pasteMonitor = nil
    }

    private func sessionStatusBar(_ session: SessionSummary) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Menu {
                    Button("打开模型选择") { sendCLICommand(session, "/model") }
                } label: {
                    SessionStatusChip(icon: "cpu", text: statusModelLabel)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("切换模型")

                Menu {
                    Button("打开 Effort 选择") { sendCLICommand(session, "/effort") }
                    Divider()
                    ForEach(["low", "medium", "high", "max"], id: \.self) { level in
                        Button(level.capitalized) {
                            sendCLICommand(session, "/effort \(level)")
                        }
                    }
                } label: {
                    SessionStatusChip(icon: "gauge", text: "Effort \(statusEffortLabel)")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("调整 Effort")

                Menu {
                    Button("Manual") { setPermissionMode(session, "Manual") }
                    Button("Accept edits") { setPermissionMode(session, "Accept edits") }
                    Button("Plan") { setPermissionMode(session, "Plan") }
                    Button("Bypass") { setPermissionMode(session, "Bypass") }
                    Divider()
                    Button("在 CLI 中设置") { sendCLICommand(session, "/permissions") }
                    Button("Auto（桌面客户端专属）") {}
                        .disabled(true)
                } label: {
                    SessionStatusChip(
                        icon: "lock.shield",
                        text: statusPermissionLabel,
                        tint: statusPermissionLabel == "Bypass" ? Theme.orange : .secondary
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("权限模式")

                Menu {
                    Button("查看上下文明细") { sendCLICommand(session, "/context") }
                    Button("压缩会话") { sendCLICommand(session, "/compact") }
                } label: {
                    contextChip
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("上下文用量")

                Menu {
                    slashMenuItems(session)
                } label: {
                    SessionStatusChip(icon: "command", text: "命令")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("斜杠命令")
            }
        }
    }

    private var statusModelLabel: String {
        if let raw = model.terminalStatus.model, !raw.isEmpty {
            return raw
        }
        if let raw = model.usage?.model, !raw.isEmpty {
            return prettyModel(raw)
        }
        if let raw = model.selectedSession?.model, !raw.isEmpty {
            return prettyModel(raw)
        }
        return "模型 —"
    }

    private var statusEffortLabel: String {
        model.terminalStatus.effort ?? "—"
    }

    private var statusPermissionLabel: String {
        model.terminalStatus.permission ?? "权限 —"
    }

    private var contextFraction: Double {
        if let percent = model.terminalStatus.contextPercent {
            return min(1, max(0, Double(percent) / 100))
        }
        let used = model.usage?.contextTokens ?? 0
        return min(1, max(0, Double(used) / 1_000_000))
    }

    private var contextChip: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 9))
                Text(contextLabel)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: proxy.size.width * contextFraction)
                }
            }
            .frame(width: 64, height: 2)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .contentShape(Rectangle())
    }

    private var contextLabel: String {
        if let used = model.usage?.contextTokens, used > 0 {
            return "上下文 ≈\(compactTokens(used))/1M"
        }
        if let percent = model.terminalStatus.contextPercent {
            return "上下文 \(percent)%"
        }
        return "上下文 —"
    }

    @ViewBuilder
    private func slashMenuItems(_ session: SessionSummary) -> some View {
        Button("压缩上下文 (/compact)") { sendCLICommand(session, "/compact") }
        Button("上下文明细 (/context)") { sendCLICommand(session, "/context") }
        Button("模型 (/model)") { sendCLICommand(session, "/model") }
        Button("Effort (/effort)") { sendCLICommand(session, "/effort") }
        Button("权限 (/permissions)") { sendCLICommand(session, "/permissions") }

        Divider()

        Button("计划模式 (/plan)") { sendCLICommand(session, "/plan") }
        Button("输出风格 (/output-style)") { sendCLICommand(session, "/output-style") }
        Button("重命名 (/rename)") { sendCLICommand(session, "/rename") }

        Divider()

        Button("分叉 (/fork)") { sendCLICommand(session, "/fork") }
        Button("回退 (/rewind)") { sendCLICommand(session, "/rewind") }
        Button("旁问 (/btw)") { sendCLICommand(session, "/btw") }
        Button("子任务 (/subtask)") { sendCLICommand(session, "/subtask") }

        Divider()

        Button("MCP (/mcp)") { sendCLICommand(session, "/mcp") }
        Button("插件 (/plugin)") { sendCLICommand(session, "/plugin") }
        Button("技能 (/skills)") { sendCLICommand(session, "/skills") }
    }

    private func sendCLICommand(_ session: SessionSummary, _ command: String) {
        guard let terminal = WorkspaceModel.allTerminalSession(forSessionID: session.id) else {
            composerNote = "该会话不在面板终端中运行，请先点右上角“打开 CLI”"
            clearComposerNoteSoon()
            return
        }
        guard terminal.running else {
            composerNote = "该会话的 CLI 尚未启动，请先在面板中打开"
            clearComposerNoteSoon()
            focusCLI(terminal)
            return
        }
        terminal.sendPrompt(command)
        focusCLI(terminal)
    }

    private func setPermissionMode(_ session: SessionSummary, _ target: String) {
        guard let terminal = WorkspaceModel.allTerminalSession(forSessionID: session.id) else {
            composerNote = "该会话不在面板终端中运行，请先点右上角“打开 CLI”"
            clearComposerNoteSoon()
            return
        }
        guard terminal.running else {
            composerNote = "该会话的 CLI 尚未启动，请先在面板中打开"
            clearComposerNoteSoon()
            focusCLI(terminal)
            return
        }
        if terminal.screenIsInputReady() {
            terminal.cyclePermissionMode(to: target)
        } else {
            terminal.sendPrompt("/permissions")
        }
        focusCLI(terminal)
    }

    private func focusCLI(_ terminal: VMTerminalSession) {
        if let window = terminal.terminalView.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            switchToWorkspace()
        }
    }

    private func prettyModel(_ raw: String) -> String {
        var text = raw
        if text.hasPrefix("claude-") {
            text = String(text.dropFirst("claude-".count))
        }
        text = text.replacingOccurrences(of: "-", with: " ")
        if let range = text.range(of: "(\\d) (\\d)", options: .regularExpression) {
            let parts = text[range].split(separator: " ")
            if parts.count == 2 {
                text.replaceSubrange(range, with: "\(parts[0]).\(parts[1])")
            }
        }
        return text
            .split(separator: " ")
            .map { String($0.prefix(1)).uppercased() + String($0.dropFirst()) }
            .joined(separator: " ")
    }

    private func compactTokens(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            return String(format: "%.1fM", Double(tokens) / 1_000_000)
        }
        if tokens >= 1_000 {
            return "\(tokens / 1_000)K"
        }
        return "\(tokens)"
    }

    private func addComposerAttachments() {
        let prepared = AttachmentStore.preparePasteboard(NSPasteboard.general)
        guard !prepared.isEmpty else {
            composerNote = "剪贴板里没有可添加的文件或图片"
            clearComposerNoteSoon()
            return
        }
        appendAttachments(prepared)
    }

    private func appendAttachments(_ prepared: [PreparedAttachment]) {
        let existing = Set(composerAttachments.map(\.vmPath))
        let additions = prepared.filter { !existing.contains($0.vmPath) }
        composerAttachments.append(contentsOf: additions)
        composerNote = additions.isEmpty ? "附件已存在" : "已添加 \(additions.count) 个附件"
        clearComposerNoteSoon()
    }

    private func clearComposerNoteSoon() {
        let note = composerNote
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if composerNote == note {
                composerNote = nil
            }
        }
    }

    private func sendComposer(_ session: SessionSummary) {
        let typed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty || !composerAttachments.isEmpty else { return }

        var text = typed
        if !composerAttachments.isEmpty {
            let paths = composerAttachments.map(\.vmPath).joined(separator: "\n")
            let block = "附件（VM 路径）：\n\(paths)"
            text = text.isEmpty ? block : text + "\n\n" + block
        }

        if WorkspaceModel.allTerminalSession(forSessionID: session.id) != nil {
            performSend(session, text: text)
            return
        }
        if session.active == true, workspace.terminalSession(forSessionID: session.id) == nil {
            externalSend = ExternalSend(session: session, text: text)
            return
        }
        performSend(session, text: text)
    }

    private func performSend(_ session: SessionSummary, text: String) {
        let sent: Bool
        if let terminal = WorkspaceModel.allTerminalSession(forSessionID: session.id), terminal.running {
            terminal.sendPrompt(text)
            focusCLI(terminal)
            sent = true
        } else if workspace.terminalSession(forSessionID: session.id) != nil {
            sent = workspace.sendPrompt(session, text: text)
        } else if TabWindowCenter.shared.terminalSession(forSessionID: session.id) != nil {
            sent = TabWindowCenter.shared.sendPrompt(forSessionID: session.id, text: text)
        } else if WorkspaceModel.allTerminalSession(forSessionID: session.id) != nil {
            composerNote = "该会话的 CLI 尚未启动，请先在它的窗口里启动"
            clearComposerNoteSoon()
            sent = false
        } else {
            sent = workspace.sendPrompt(session, text: text)
        }
        guard sent else {
            return
        }
        composerText = ""
        composerAttachments.removeAll()
        composerNote = "已发送"
        model.activateLiveSoon()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if composerNote == "已发送" {
                composerNote = nil
            }
        }
    }

    private func detailFooter(_ session: SessionSummary) -> some View {
        HStack(spacing: 5) {
            if model.live {
                Badge(text: "实时 \(model.liveMessageCount) 条", color: Theme.green, icon: "circle.fill")
                Badge(text: "\(model.liveToolCount) 次工具")
                Badge(text: byteString(model.liveSize))
            } else {
                Badge(text: "\(session.messages) 条消息")
                Badge(text: "\(session.toolCalls) 次工具")
                if let compact = session.compactCount, compact > 0 {
                    Badge(text: "\(compact) 个压缩点", color: Theme.orange)
                }
                Badge(text: byteString(session.size))
            }
            Spacer()
            Text(session.file)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Actions

    private func openCLI(_ session: SessionSummary) {
        if TabWindowCenter.shared.focusWindow(forSessionID: session.id) {
            return
        }
        if session.active == true, workspace.terminalSession(forSessionID: session.id) == nil {
            externalCLISession = session
            return
        }
        performOpenCLI(session)
    }

    private func performOpenCLI(_ session: SessionSummary) {
        _ = workspace.ensureSession(session)
        if let windowHost {
            windowHost.open(model: workspace)
        } else {
            switchToWorkspace()
        }
    }

    private func resume(_ session: SessionSummary) {
        if TabWindowCenter.shared.focusWindow(forSessionID: session.id) {
            return
        }
        _ = workspace.ensureSession(session)
        switchToWorkspace()
    }

    private func fork(_ session: SessionSummary) {
        workspace.openFork(session)
        switchToWorkspace()
    }

    private func nodeFork(_ session: SessionSummary) {
        guard let node = model.selectedNode else { return }
        if model.capabilities?.flags.canResumeSessionAt == true {
            workspace.openResumeAt(session, messageID: node.uuid ?? node.id)
            switchToWorkspace()
            return
        }
        model.forkAtNode(session, node: node) { forked, error in
            if let error {
                actionError = error
                return
            }
            guard let forked else { return }
            let parent = forked.forkParentTitle ?? session.title
            let shortParent = parent.count > 14 ? String(parent.prefix(14)) + "…" : parent
            let time = forkTimeLabel(forked.forkCreatedAt)
            let title = "分叉 · \(shortParent)" + (time.isEmpty ? "" : " · \(time)")
            workspace.openForkedSession(forked, originalPrompt: node.text, title: title)
            switchToWorkspace()
        }
    }

    private func deleteSelected() {
        model.deleteSelectedSession { error in
            if let error { actionError = error }
        }
    }

    private func openNewSession(_ path: String) {
        workspace.openNewSession(cwd: path)
        switchToWorkspace()
    }

    private func openContinue(_ path: String) {
        workspace.openContinue(cwd: path)
        switchToWorkspace()
    }

    private func loadGitStatus(_ path: String) {
        model.gitStatus(for: path) { text, error in
            if let error {
                actionError = error
            } else {
                gitStatusTitle = URL(fileURLWithPath: path).lastPathComponent
                gitStatusText = text ?? "(无输出)"
            }
        }
    }

    private func runFullTextSearch() {
        model.runFullTextSearch { error in
            if let error {
                actionError = error
            } else {
                showSearchResults = true
            }
        }
    }

    private func openSessionWindow(_ session: SessionSummary) {
        if session.active == true {
            pendingWindowSession = session
            showWindowConfirm = true
            return
        }
        launchSessionWindow(session)
    }

    private func launchSessionWindow(_ session: SessionSummary) {
        let payload = DetachedSession(
            cwd: session.cwd ?? VMHelper.guestHome,
            resumeID: session.id,
            skipPermissions: true,
            title: session.title,
            mode: "resume"
        )
        openWindow(id: "session-window", value: payload)
    }

    private func prepareWorktree(_ session: SessionSummary) {
        let repo = session.cwd ?? VMHelper.guestHome
        let stamp = timestampSlug()
        let name = URL(fileURLWithPath: repo).lastPathComponent
        worktreeRepo = repo
        worktreeBranch = "claude-\(stamp)"
        worktreePath = VMHelper.guestHome + "/worktrees/\(name)-\(stamp)"
        worktreeError = nil
        worktreeSession = session
    }

    private func createWorktree() {
        worktreeError = nil
        model.createWorktree(repo: worktreeRepo, branch: worktreeBranch, path: worktreePath) { path, error in
            if let error {
                worktreeError = error
                return
            }
            if let path {
                worktreeSession = nil
                workspace.openNewSession(cwd: path)
                switchToWorkspace()
            }
        }
    }

    // MARK: - Sheets

    private var addProjectSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            sheetTitle("添加项目", icon: "folder.badge.plus")
            Text("输入虚拟机内已存在的绝对路径，面板会把它加入项目列表。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("VM 路径，例如 \(VMHelper.guestHome) 或 /Volumes/My Shared Files/Home/your-project", text: $addPath)
                .textFieldStyle(.roundedBorder)
            if let addError {
                Text(addError).font(.system(size: 10.5)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") {
                    showAddProject = false
                    addError = nil
                }
                .buttonStyle(QuietButtonStyle())
                Button("添加") {
                    model.addProject(path: addPath) { error in
                        if let error {
                            addError = error
                        } else {
                            showAddProject = false
                            addPath = ""
                            addError = nil
                        }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 580)
    }

    private var searchResultsSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            sheetTitle("全文搜索：\(model.search)", icon: "text.magnifyingglass")
            if model.searchMatches.isEmpty {
                Text("没有匹配结果")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.searchMatches) { match in
                    Button {
                        model.openSearchMatch(match)
                        showSearchResults = false
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(match.title).font(.callout).lineLimit(1)
                                Spacer()
                                Text(relativeTime(match.updated))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(match.cwd ?? "")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(match.snippet)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                Button("关闭") { showSearchResults = false }
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 760, height: 520)
    }

    private func aliasSheet(_ session: SessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sheetTitle("重命名会话", icon: "tag")
            Text(session.id)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            TextField("名称（留空恢复默认）", text: $aliasText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { aliasSheetSession = nil }
                    .buttonStyle(QuietButtonStyle())
                Button("保存") {
                    model.setAlias(aliasText, for: session)
                    aliasSheetSession = nil
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func worktreeSheet(_ session: SessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sheetTitle("创建隔离 worktree", icon: "arrow.triangle.branch")
            Text("会在 VM 内执行 git worktree add，并创建新目录；会话会在新 worktree 中启动。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("仓库路径", text: $worktreeRepo)
                .textFieldStyle(.roundedBorder)
            TextField("新分支名", text: $worktreeBranch)
                .textFieldStyle(.roundedBorder)
            TextField("worktree 路径", text: $worktreePath)
                .textFieldStyle(.roundedBorder)
            if let worktreeError {
                Text(worktreeError).font(.system(size: 10.5)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { worktreeSession = nil }
                    .buttonStyle(QuietButtonStyle())
                Button("创建并打开") { createWorktree() }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func forkWizardSheet(_ node: TimelineNode) -> some View {
        let branchName = "branch-" + timestampSlug()
        return VStack(alignment: .leading, spacing: 12) {
            sheetTitle("从节点分叉（两步向导）", icon: "scissors")
            if let session = model.selectedSession {
                Text("会话：\(session.title)").font(.callout)
            }
            Text("当前 CLI 未暴露 --resume-session-at，使用 /branch + /rewind 完成分叉：")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 在 Claude 中执行：").font(.caption.bold())
                Text("/branch \(branchName)")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                Text("2. 执行 /rewind，选择下面这条提问：").font(.caption.bold())
                Text(node.text.prefix(400))
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text("3. 选择「只还原对话」，修改 prompt 后重新发送。")
                    .font(.caption)
                Text("注意：只在 /branch 生成的副本里 /rewind，原会话不要动。")
                    .font(.caption)
                    .foregroundStyle(.orange)
                if model.capabilities?.sdkAvailable == false {
                    Text("如需任意节点精确分叉，可在 VM 安装 Claude Agent SDK 后使用 resume_session_at；面板不会自动安装。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("打开原会话") {
                    if let session = model.selectedSession {
                        workspace.openResume(session)
                        switchToWorkspace()
                    }
                    forkWizardNode = nil
                }
                Button("复制 /branch 命令") { copy("/branch \(branchName)") }
                Button("复制这条提问") { copy(node.text) }
                Spacer()
                Button("关闭") { forkWizardNode = nil }
            }
        }
        .padding(20)
        .frame(minWidth: 560)
    }

    private var capabilitiesSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            sheetTitle("Claude 能力", icon: "sparkles")
            if let caps = model.capabilities {
                Text("版本：\(caps.version)")
                Text("末尾分叉（--fork-session）：\(caps.flags.canForkSession ? "支持" : "不支持")")
                Text("指定会话 ID（--session-id）：\(caps.flags.canSessionId ? "支持" : "不支持")")
                Text("节点分叉（--resume-session-at）：\(caps.flags.canResumeSessionAt ? "支持" : "不支持")")
                Text("SDK 精确分叉：\(caps.sdkAvailable ? "可用" : "不可用")")
                Text("启动器：\(caps.launcherStatus.isEmpty ? "未配置" : caps.launcherStatus)").lineLimit(2)
                Text("帮助片段：").font(.caption.bold())
                ScrollView {
                    Text(caps.helpExcerpt ?? "")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 220)
            } else {
                ProgressView()
            }
            HStack {
                Button("刷新能力") { model.reloadCapabilities() }
                    .buttonStyle(QuietButtonStyle())
                Spacer()
                Button("关闭") { showCapabilities = false }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    // MARK: - Helpers

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func shortVersion(_ version: String) -> String {
        version.split(separator: " ").first.map(String.init) ?? version
    }

    private func shortModel(_ model: String) -> String {
        let lower = model.lowercased()
        if lower.contains("opus") { return "Opus" }
        if lower.contains("sonnet") { return "Sonnet" }
        if lower.contains("haiku") { return "Haiku" }
        return model.count > 14 ? String(model.prefix(14)) : model
    }

    private func relativeTime(_ epoch: Double) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        let now = Date()
        if date > now.addingTimeInterval(30) {
            return "刚刚"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func timestampSlug() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

private struct ProjectRowView: View {
    let project: ProjectRow
    let selected: Bool
    let toggleFavorite: () -> Void
    @State private var hovering = false

    private var tint: Color { projectTint(project.path) }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.13))
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: project.manual ? "folder.badge.plus" : "folder.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(tint)
                )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(project.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if project.favorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(Theme.orange)
                    }
                }
                Text(project.path)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text("\(project.sessionCount) 个会话")
                    if project.hostPath != nil {
                        Text("宿主共享")
                            .foregroundStyle(Theme.accent)
                    }
                }
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 2)

            Button(action: toggleFavorite) {
                Image(systemName: project.favorite ? "star.fill" : "star")
                    .font(.system(size: 10))
                    .foregroundStyle(project.favorite ? Theme.orange : Color.secondary.opacity(0.55))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(project.favorite || hovering ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    selected
                        ? Theme.accent.opacity(0.12)
                        : (hovering ? Color.primary.opacity(0.04) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(selected ? Theme.accent.opacity(0.22) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private struct TimelineRow: View {
    let node: TimelineNode
    let selected: Bool
    let onSelect: () -> Void

    var body: some View {
        if node.kind == "user" {
            Button(action: onSelect) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 9) {
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Theme.separator)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 18, height: 18)
                    .overlay(
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                    )
            }
            .frame(width: 18)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(color.opacity(0.10), in: Capsule())
                    Text(time)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if node.kind == "user" {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 10))
                            .foregroundStyle(selected ? Theme.accent : Color.secondary.opacity(0.5))
                    }
                }

                if node.kind == "tool" {
                    Text(node.toolSummary.isEmpty ? node.toolName : node.toolSummary)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.035))
                        )
                } else if node.kind == "compact" {
                    Text(node.text)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.orange)
                } else {
                    Text(node.text)
                        .font(.system(size: 11.5))
                        .lineLimit(node.kind == "user" ? 7 : 12)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(border, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    private var background: Color {
        if node.kind == "user" {
            return Theme.accent.opacity(selected ? 0.12 : 0.05)
        }
        return .clear
    }

    private var border: Color {
        if node.kind == "user" && selected {
            return Theme.accent.opacity(0.25)
        }
        return .clear
    }

    private var label: String {
        switch node.kind {
        case "user": return "你"
        case "assistant": return "Claude"
        case "tool": return node.toolName.isEmpty ? "工具" : node.toolName
        case "compact": return "压缩点"
        default: return node.kind
        }
    }

    private var color: Color {
        switch node.kind {
        case "user": return Theme.accent
        case "assistant": return Theme.accentAlt
        case "tool": return .secondary
        case "compact": return Theme.orange
        default: return .secondary
        }
    }

    private var time: String {
        guard let timestamp = node.timestamp, timestamp.count >= 19 else { return "" }
        let start = timestamp.index(timestamp.startIndex, offsetBy: 11)
        let end = timestamp.index(start, offsetBy: 8)
        return String(timestamp[start..<end])
    }
}
