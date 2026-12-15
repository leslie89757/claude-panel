import AppKit
import SwiftUI

private struct ProjectGroup: Identifiable {
    let project: ProjectRow
    let sessions: [SessionSummary]
    var id: String { project.path }
}

struct SidebarLibraryView: View {
    @ObservedObject var model: ManagementModel
    @ObservedObject var workspace: WorkspaceModel
    let openManagement: () -> Void
    let openWorkspace: () -> Void
    @ObservedObject private var aliasStore = AliasStore.shared

    @State private var aliasSession: SessionSummary?
    @State private var aliasText = ""
    @State private var pendingDelete: SessionSummary?
    @State private var deleteError: String?
    @State private var addProjectError: String?
    @State private var hoveredProjectPath: String?
    @State private var hoveredSessionID: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            searchBar

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if visibleProjects.isEmpty {
                        emptyLibraryState
                    }

                    ForEach(visibleProjects) { group in
                        projectRow(group.project, sessions: group.sessions)

                        if isExpanded(group.project) {
                            ForEach(model.sessionTree(for: group.sessions)) { item in
                                sessionRow(item, projectPath: group.project.path)
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
            .animation(.easeInOut(duration: 0.18), value: model.expandedProjects)
            .animation(.easeInOut(duration: 0.18), value: model.normalizedSearchTerm)
        }
        .sheet(item: $aliasSession) { session in
            aliasSheet(session)
        }
        .confirmationDialog(
            "删除会话？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("移到 panel-trash", role: .destructive) {
                guard let session = pendingDelete else { return }
                pendingDelete = nil
                model.selectSession(session)
                model.deleteSelectedSession { error in
                    if let error { deleteError = error }
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("transcript 会移到 VM 内的 ~/.claude/panel-trash，可以手动恢复。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("好", role: .cancel) { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .alert("无法添加项目", isPresented: Binding(
            get: { addProjectError != nil },
            set: { if !$0 { addProjectError = nil } }
        )) {
            Button("好", role: .cancel) { addProjectError = nil }
        } message: {
            Text(addProjectError ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .workspaceSessionStarted)) { _ in
            for delay in [3.0, 10.0, 25.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    model.refreshProjects()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshProjects()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if NSApp.isActive {
                    model.refreshProjects()
                }
            }
        }
    }

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "添加项目"
        panel.message = "选择项目文件夹，面板会自动转换为 VM 共享路径"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let vmPath = VMPathMapper.vmPath(for: url) else {
            addProjectError = "该文件夹不在 Parallels 共享目录中，VM 无法访问。请选择主目录下的文件夹，或在管理页手动填写 VM 路径。"
            return
        }
        model.addProject(path: vmPath) { error in
            if let error {
                addProjectError = error
            }
        }
    }

    private var visibleProjects: [ProjectGroup] {
        let searching = !model.normalizedSearchTerm.isEmpty
        return model.projects.compactMap { project in
            let sessions = model.sessions(forProject: project.path)
            if searching && sessions.isEmpty { return nil }
            return ProjectGroup(project: project, sessions: sessions)
        }
    }

    private func isExpanded(_ project: ProjectRow) -> Bool {
        !model.normalizedSearchTerm.isEmpty || model.expandedProjects.contains(project.path)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("资料库")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                libraryIconButton("arrow.clockwise", help: "刷新资料库") {
                    model.refreshProjects()
                }
                libraryIconButton("plus", help: "添加项目") {
                    chooseProjectFolder()
                }
            }
            Text("\(model.projects.count) 个项目 · \(model.allSessions.count) 个会话")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .padding(.leading, 16)
        }
        .padding(.horizontal, 13)
        .padding(.top, 12)
        .padding(.bottom, 7)
    }

    private func libraryIconButton(
        _ icon: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(0.04), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var emptyLibraryState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.normalizedSearchTerm.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.5))
            Text(
                model.normalizedSearchTerm.isEmpty
                    ? (model.loadingProjects ? "正在载入资料库…" : "还没有项目")
                    : "没有匹配的会话"
            )
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            if model.normalizedSearchTerm.isEmpty && !model.loadingProjects {
                Button("添加项目") { chooseProjectFolder() }
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private var searchBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索会话", text: $model.search)
                .textFieldStyle(.plain)
                .font(.system(size: 10.5))
            if !model.search.isEmpty {
                Button {
                    model.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .padding(.horizontal, 9)
        .padding(.bottom, 6)
    }

    private func projectRow(_ project: ProjectRow, sessions: [SessionSummary]) -> some View {
        let expanded = isExpanded(project)
        let selected = model.selectedSession?.cwd == project.path
        let hovered = hoveredProjectPath == project.path
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                model.toggleProjectExpansion(project.path)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 9)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(projectTint(project.path).opacity(0.16))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: "folder.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(projectTint(project.path))
                    )
                Text(project.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if project.favorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(Theme.orange)
                }
                Spacer(minLength: 2)
                Text("\(sessions.count)")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        (selected ? Theme.accent.opacity(0.13) : Color.primary.opacity(0.045)),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        selected
                            ? Theme.accent.opacity(0.10)
                            : (hovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(alignment: .leading) {
                if selected {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 2, height: 16)
                        .padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(project.path)
        .onHover { hoveredProjectPath = $0 ? project.path : nil }
        .contextMenu {
            Button(project.favorite ? "取消收藏" : "收藏") {
                model.toggleFavorite(project.path)
            }
            Button("打开新会话") {
                workspace.openNewSession(cwd: project.path)
                openWorkspace()
            }
            Button("继续最近会话") {
                workspace.openContinue(cwd: project.path)
                openWorkspace()
            }
            if let host = project.hostPath {
                Button("在 Finder 显示") { reveal(host) }
            }
            Button("复制路径") { copy(project.path) }
            Divider()
            Button("从面板移除", role: .destructive) {
                model.removeProject(project.path)
            }
        }
    }

    private func sessionRow(_ item: SessionTreeItem, projectPath: String) -> some View {
        let session = item.session
        let selected = model.selectedSession?.id == session.id
        let hovered = hoveredSessionID == session.id
        let isFork = session.forkParentID != nil
        let title = aliasStore.alias(for: session.id)
            ?? (isFork ? forkRowTitle(session, orphan: item.depth == 0) : session.title)
        let collapsed = model.collapsedForkParents.contains(session.id)

        return Button {
            model.selectSession(session)
            openManagement()
        } label: {
            HStack(alignment: .top, spacing: 6) {
                Group {
                    if item.childCount > 0 {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else if item.depth > 0 {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 7))
                            .foregroundStyle(.tertiary)
                    } else if session.active == true {
                        ZStack {
                            Circle().fill(Theme.green.opacity(0.16)).frame(width: 9, height: 9)
                            Circle().fill(Theme.green).frame(width: 5, height: 5)
                        }
                    } else {
                        Circle()
                            .fill(Color.secondary.opacity(0.32))
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(width: 10, height: 15)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                        if item.childCount > 0 {
                            Text("\(item.childCount)")
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Theme.accent.opacity(0.10), in: Capsule())
                        }
                        Spacer(minLength: 2)
                        Text(relativeTime(session.updated))
                            .font(.system(size: 8.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }

                    HStack(spacing: 4) {
                        if isFork, let prompt = firstLine(session.forkPrompt, limit: 30) {
                            Text(prompt)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("\(session.messages) 条")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                            if !session.model.isEmpty {
                                Text(shortModel(session.model))
                                    .font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Theme.accent.opacity(0.09), in: Capsule())
                            }
                        }
                        if session.active == true {
                            HStack(spacing: 3) {
                                Circle().fill(Theme.green).frame(width: 4, height: 4)
                                Text("运行中")
                                    .font(.system(size: 8, weight: .medium))
                            }
                            .foregroundStyle(Theme.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Theme.green.opacity(0.10), in: Capsule())
                        }
                    }
                }
            }
            .padding(.leading, 12 + CGFloat(item.depth) * 11)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        selected
                            ? Theme.accent.opacity(0.11)
                            : (hovered ? Color.primary.opacity(0.035) : Color.clear)
                    )
            )
            .overlay(alignment: .leading) {
                if selected {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 2, height: 18)
                        .padding(.leading, 6)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(selected ? Theme.accent.opacity(0.20) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(session.id)
        .onHover { hoveredSessionID = $0 ? session.id : nil }
        .contextMenu {
            Button("重命名…") {
                aliasText = aliasStore.alias(for: session.id) ?? ""
                aliasSession = session
            }
            Button("复制会话 ID") { copy(session.id) }
            if let host = session.hostPath {
                Button("在 Finder 显示") { reveal(host) }
            }
            if item.childCount > 0 {
                Button(collapsed ? "展开分叉" : "收起分叉") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        model.toggleForkExpansion(session.id)
                    }
                }
            }
            Button("继续会话") {
                _ = workspace.ensureSession(session)
                openWorkspace()
            }
            Divider()
            Button("删除会话", role: .destructive) {
                pendingDelete = session
            }
            .disabled(session.active == true)
        }
        .draggable("session:" + session.id)
        .dropDestination(for: String.self) { tokens, _ in
            guard let token = tokens.first, token.hasPrefix("session:") else { return false }
            let source = String(token.dropFirst("session:".count))
            return model.moveSession(source, before: session.id, projectPath: projectPath)
        }
    }

    private func aliasSheet(_ session: SessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("重命名会话")
                    .font(.system(size: 15, weight: .semibold))
            }
            TextField("会话名称（留空恢复默认标题）", text: $aliasText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            HStack {
                Spacer()
                Button("取消") { aliasSession = nil }
                    .buttonStyle(QuietButtonStyle())
                Button("保存") {
                    model.setAlias(aliasText, for: session)
                    aliasSession = nil
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func relativeTime(_ timestamp: Double) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(
            for: Date(timeIntervalSince1970: timestamp),
            relativeTo: Date()
        )
    }

    private func shortModel(_ model: String) -> String {
        let lower = model.lowercased()
        if lower.contains("opus") { return "Opus" }
        if lower.contains("sonnet") { return "Sonnet" }
        if lower.contains("haiku") { return "Haiku" }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.count > 12 ? String(trimmed.prefix(12)) : trimmed
    }

    private func forkRowTitle(_ session: SessionSummary, orphan: Bool) -> String {
        var parts = ["分叉"]
        if orphan, let parent = session.forkParentTitle, !parent.isEmpty {
            parts.append(parent.count > 12 ? String(parent.prefix(12)) + "…" : parent)
        }
        if let epoch = session.forkCreatedAt {
            let date = Date(timeIntervalSince1970: epoch)
            let formatter = DateFormatter()
            formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd"
            parts.append(formatter.string(from: date))
        }
        return parts.joined(separator: " · ")
    }

    private func firstLine(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = text.split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
