import AppKit
import Foundation
import Combine

final class ManagementModel: ObservableObject {
    @Published private(set) var projects: [ProjectRow] = []
    @Published private(set) var sessions: [SessionSummary] = []
    @Published private(set) var allSessions: [SessionSummary] = []
    @Published var expandedProjects: Set<String> = []
    @Published var selectedProjectPath: String?
    @Published private(set) var selectedSession: SessionSummary?
    @Published private(set) var timeline: TimelineResponse?
    @Published private(set) var capabilities: Capabilities?
    @Published private(set) var loadingProjects = false
    @Published private(set) var loadingSessions = false
    @Published private(set) var loadingTimeline = false
    @Published private(set) var loadingCapabilities = false
    @Published var error: String?
    @Published var search = ""
    @Published var selectedNodeID: String?
    @Published private(set) var searchMatches: [SearchMatch] = []
    @Published private(set) var fullTextSearching = false
    @Published private(set) var forkingNodeID: String?
    @Published private(set) var collapsedForkParents: Set<String> = []
    @Published private(set) var orderRevision = 0
    @Published private(set) var live = false
    @Published private(set) var liveNodes: [TimelineNode] = []
    @Published private(set) var liveSize = 0
    @Published private(set) var streamingScreen = ""
    @Published private(set) var artifacts: [ArtifactFile] = []
    @Published private(set) var artifactsTruncated = false
    @Published private(set) var loadingArtifacts = false
    @Published var artifactsVisible = false
    @Published private(set) var selectedArtifact: ArtifactFile?
    @Published private(set) var artifactImage: NSImage?
    @Published private(set) var artifactText: String?
    @Published private(set) var artifactError: String?
    @Published private(set) var artifactLoading = false
    @Published private(set) var terminalStatus = TerminalScreenStatus()
    @Published private(set) var usage: SessionUsage?
    @Published private(set) var loadingUsage = false
    @Published private(set) var vmChannelDown = false
    @Published private(set) var repairingConnection = false

    var screenProvider: ((String) -> String?)?
    var generatingProvider: ((String) -> Bool)?
    var statusProvider: ((String) -> TerminalScreenStatus?)?

    private let query = QueryService.shared
    private let artifactQuery = QueryService()
    private let usageQuery = QueryService()
    private let meta = ProjectMetaStore.shared
    private var capabilitiesLoaded = false
    private var pendingSessionID: String?
    private var sessionCache: [String: CachedSession] = [:]
    private var liveTimer: Timer?
    private var screenTimer: Timer?
    private var usageTimer: Timer?
    private var statusTimer: Timer?
    private var liveOffset = 0
    private var liveSessionID: String?
    private var livePollInFlight = false
    private var usageInFlight = false
    private var artifactToken = UUID()
    private var artifactsUserToggled = false

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
            .appendingPathComponent("session-cache.json")
    }

    init() {
        if let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([String: CachedSession].self, from: data) {
            sessionCache = decoded
        }
    }

    var normalizedSearchTerm: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func matchesSearch(_ session: SessionSummary, term: String) -> Bool {
        session.title.lowercased().contains(term)
            || (AliasStore.shared.alias(for: session.id) ?? "").lowercased().contains(term)
            || (session.firstPrompt ?? "").lowercased().contains(term)
            || (session.forkPrompt ?? "").lowercased().contains(term)
            || session.id.lowercased().contains(term)
            || (session.cwd ?? "").lowercased().contains(term)
    }

    var filteredSessions: [SessionSummary] {
        let term = normalizedSearchTerm
        guard !term.isEmpty else { return sessions }
        return sessions.filter { matchesSearch($0, term: term) }
    }

    var filteredAllSessions: [SessionSummary] {
        let term = normalizedSearchTerm
        guard !term.isEmpty else { return allSessions }
        return allSessions.filter { matchesSearch($0, term: term) }
    }

    func sessions(forProject path: String) -> [SessionSummary] {
        filteredAllSessions.filter { ($0.cwd ?? "") == path }
    }

    func toggleProjectExpansion(_ path: String) {
        if expandedProjects.contains(path) {
            expandedProjects.remove(path)
        } else {
            expandedProjects.insert(path)
        }
    }

    var sessionTree: [SessionTreeItem] {
        tree(from: filteredSessions)
    }

    func sessionTree(for list: [SessionSummary]) -> [SessionTreeItem] {
        tree(from: list)
    }

    private func tree(from visible: [SessionSummary]) -> [SessionTreeItem] {
        let ids = Set(visible.map(\.id))
        var byParent: [String: [SessionSummary]] = [:]
        var roots: [SessionSummary] = []
        for session in visible {
            if let parent = session.forkParentID, ids.contains(parent) {
                byParent[parent, default: []].append(session)
            } else {
                roots.append(session)
            }
        }

        var result: [SessionTreeItem] = []
        var visited = Set<String>()

        func append(_ session: SessionSummary, depth: Int) {
            guard !visited.contains(session.id) else { return }
            visited.insert(session.id)
            let children = orderedSessions(
                byParent[session.id] ?? [],
                key: "children:\(session.id)"
            ) { ($0.forkCreatedAt ?? 0) < ($1.forkCreatedAt ?? 0) }
            result.append(
                SessionTreeItem(
                    session: session,
                    depth: depth,
                    childCount: children.count
                )
            )
            if !collapsedForkParents.contains(session.id) {
                for child in children {
                    append(child, depth: depth + 1)
                }
            }
        }

        let orderedRoots = orderedSessions(roots, key: "roots") { $0.updated > $1.updated }
        for session in orderedRoots {
            append(session, depth: 0)
        }
        for session in orderedSessions(
            visible.filter { !visited.contains($0.id) },
            key: "roots",
            fallback: { $0.updated > $1.updated }
        ) {
            append(session, depth: 0)
        }
        return result
    }

    private func orderedSessions(
        _ list: [SessionSummary],
        key: String,
        fallback: (SessionSummary, SessionSummary) -> Bool
    ) -> [SessionSummary] {
        let order = SessionOrderStore.shared.ids(for: key)
        return list.sorted { lhs, rhs in
            let left = order.firstIndex(of: lhs.id)
            let right = order.firstIndex(of: rhs.id)
            switch (left, right) {
            case let (left?, right?) where left != right:
                return left < right
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return fallback(lhs, rhs)
            }
        }
    }

    @discardableResult
    func moveSession(_ sourceID: String, before targetID: String) -> Bool {
        moveSession(sourceID, before: targetID, in: sessionTree)
    }

    func moveSession(_ sourceID: String, before targetID: String, projectPath: String) -> Bool {
        let list = allSessions.filter { ($0.cwd ?? "") == projectPath }
        return moveSession(sourceID, before: targetID, in: sessionTree(for: list))
    }

    private func moveSession(
        _ sourceID: String,
        before targetID: String,
        in tree: [SessionTreeItem]
    ) -> Bool {
        guard sourceID != targetID else { return false }
        guard let source = tree.first(where: { $0.session.id == sourceID }),
              let target = tree.first(where: { $0.session.id == targetID }) else {
            return false
        }

        let key: String
        let scope: (SessionTreeItem) -> Bool
        if source.depth == 0 && target.depth == 0 {
            key = "roots"
            scope = { $0.depth == 0 }
        } else if source.depth > 0, target.depth > 0,
                  let parent = source.session.forkParentID,
                  source.session.forkParentID == target.session.forkParentID {
            key = "children:\(parent)"
            scope = { $0.depth > 0 && $0.session.forkParentID == parent }
        } else {
            return false
        }

        let visibleIDs = tree.filter(scope).map(\.session.id)
        var ids = SessionOrderStore.shared.ids(for: key)
        for id in visibleIDs where !ids.contains(id) {
            ids.append(id)
        }
        let sourceIndex = ids.firstIndex(of: sourceID)
        let targetIndex = ids.firstIndex(of: targetID)
        ids.removeAll { $0 == sourceID }
        guard var insertIndex = ids.firstIndex(of: targetID) else { return false }
        if let sourceIndex, let targetIndex, sourceIndex < targetIndex {
            insertIndex += 1
        }
        insertIndex = min(insertIndex, ids.count)
        ids.insert(sourceID, at: insertIndex)
        SessionOrderStore.shared.set(ids, for: key)
        orderRevision += 1
        return true
    }

    func toggleForkExpansion(_ sessionID: String) {
        if collapsedForkParents.contains(sessionID) {
            collapsedForkParents.remove(sessionID)
        } else {
            collapsedForkParents.insert(sessionID)
        }
    }

    var selectedNode: TimelineNode? {
        guard let id = selectedNodeID else { return nil }
        return displayNodes.first { $0.id == id }
    }

    var displayNodes: [TimelineNode] {
        live ? liveNodes : (timeline?.nodes ?? [])
    }

    var hasTranscript: Bool {
        live || timeline != nil
    }

    var transcriptTruncated: Bool {
        timeline?.truncated == true
    }

    var liveMessageCount: Int {
        liveNodes.filter { $0.kind == "user" || $0.kind == "assistant" }.count
    }

    var liveToolCount: Int {
        liveNodes.filter { $0.kind == "tool" }.count
    }

    var canForkAtSelectedNode: Bool {
        capabilities?.flags.canResumeSessionAt == true && selectedNode?.kind == "user"
    }

    func refreshProjects() {
        guard !loadingProjects else { return }
        loadingProjects = true
        error = nil

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: ProjectsResponse = try self.query.decode(
                    ProjectsResponse.self, operation: "projects", timeout: 20
                )
                DispatchQueue.main.async {
                    let rows = response.projects.map { project -> ProjectRow in
                        let meta = self.meta.meta(for: project.path)
                        return ProjectRow(
                            path: project.path,
                            name: project.name,
                            sessionCount: project.sessionCount,
                            lastActivity: project.lastActivity,
                            hostPath: project.hostPath,
                            favorite: meta.favorite,
                            manual: meta.manual
                        )
                    }
                    var all = rows
                    for (path, meta) in self.meta.items where meta.manual {
                        if !all.contains(where: { $0.path == path }) {
                            all.append(ProjectRow(
                                path: path,
                                name: URL(fileURLWithPath: path).lastPathComponent,
                                sessionCount: 0,
                                lastActivity: 0,
                                hostPath: nil,
                                favorite: meta.favorite,
                                manual: true
                            ))
                        }
                    }
                    all.sort { lhs, rhs in
                        if lhs.favorite != rhs.favorite { return lhs.favorite && !rhs.favorite }
                        if lhs.lastActivity != rhs.lastActivity { return lhs.lastActivity > rhs.lastActivity }
                        return lhs.name.lowercased() < rhs.name.lowercased()
                    }
                    self.projects = all
                    self.loadingProjects = false
                    self.vmChannelDown = false
                    self.error = nil
                    if let selected = self.selectedProjectPath, !all.contains(where: { $0.path == selected }) {
                        self.selectedProjectPath = nil
                    }
                    if self.selectedProjectPath == nil, let first = all.first {
                        self.selectedProjectPath = first.path
                        self.expandedProjects.insert(first.path)
                    }
                    self.loadSessions()
                }
            } catch {
                DispatchQueue.main.async {
                    self.loadingProjects = false
                    self.applyError(error)
                }
            }
        }
    }

    func loadCapabilities() {
        guard !loadingCapabilities, !capabilitiesLoaded else { return }
        loadingCapabilities = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let caps: Capabilities = try self.query.decode(
                    Capabilities.self, operation: "capabilities", timeout: 15
                )
                DispatchQueue.main.async {
                    self.capabilities = caps
                    self.loadingCapabilities = false
                    self.capabilitiesLoaded = true
                }
            } catch {
                DispatchQueue.main.async {
                    self.loadingCapabilities = false
                    self.applyError(error)
                }
            }
        }
    }

    func reloadCapabilities() {
        capabilitiesLoaded = false
        loadCapabilities()
    }

    func retryConnection() {
        QueryService.shared.clearChannelCooldown()
        error = nil
        loadingProjects = false
        loadingCapabilities = false
        capabilitiesLoaded = false
        refreshProjects()
        loadCapabilities()
    }

    func repairVMConnection() {
        guard !repairingConnection else { return }
        repairingConnection = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let repaired = VMChannelRepair.repair()
            DispatchQueue.main.async {
                self.repairingConnection = false
                if repaired {
                    self.vmChannelDown = false
                    QueryService.shared.clearChannelCooldown()
                    self.loadingProjects = false
                    self.loadingCapabilities = false
                    self.capabilitiesLoaded = false
                    self.refreshProjects()
                    self.loadCapabilities()
                } else {
                    self.error = "自动修复失败：请在 Parallels 中手动重启 macOS 虚拟机，然后点「重试」。"
                }
            }
        }
    }

    private func applyError(_ error: Error) {
        if (error as? QueryError)?.channelDown == true {
            vmChannelDown = true
        }
        self.error = error.localizedDescription
    }

    func selectProject(_ path: String?) {
        stopLiveUpdates(clear: true)
        selectedProjectPath = path
        selectedSession = nil
        timeline = nil
        selectedNodeID = nil
        loadSessions()
    }

    func loadSessions() {
        guard !loadingSessions else { return }
        loadingSessions = true
        let project = selectedProjectPath
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let index: SessionIndexResponse = try self.query.decode(
                    SessionIndexResponse.self,
                    operation: "session_index"
                )

                var activeMap: [String: ActiveSessionInfo] = [:]
                for info in index.active {
                    activeMap[info.sessionId] = info
                }
                var entryMap: [String: SessionIndexEntry] = [:]
                for entry in index.files {
                    entryMap[entry.file] = entry
                }

                let indexFiles = Set(index.files.map { $0.file })
                self.sessionCache = self.sessionCache.filter { indexFiles.contains($0.key) }

                let changed = index.files.filter { entry in
                    guard let cached = self.sessionCache[entry.file] else { return true }
                    return cached.mtime != entry.mtime || cached.size != entry.size
                }

                if !changed.isEmpty {
                    let parsed: SessionSummariesResponse = try self.query.decode(
                        SessionSummariesResponse.self,
                        operation: "session_summaries",
                        arguments: changed.map { $0.file }
                    )
                    for summary in parsed.sessions {
                        if let entry = entryMap[summary.file] {
                            self.sessionCache[summary.file] = CachedSession(
                                mtime: entry.mtime,
                                size: entry.size,
                                summary: summary
                            )
                        }
                    }
                }

                var all: [SessionSummary] = []
                for entry in index.files {
                    guard var cached = self.sessionCache[entry.file] else { continue }
                    if let info = activeMap[cached.summary.id] {
                        cached.summary.active = true
                        cached.summary.activeStatus = info.status
                        cached.summary.activeName = info.name
                    } else {
                        cached.summary.active = false
                        cached.summary.activeStatus = nil
                        cached.summary.activeName = nil
                    }
                    self.sessionCache[entry.file] = cached
                    all.append(cached.summary)
                }

                for index in all.indices {
                    if let info = ForkStore.shared.info(for: all[index].id) {
                        all[index].forkParentID = info.parentID
                        all[index].forkParentTitle = info.parentTitle
                        all[index].forkPrompt = info.prompt
                        all[index].forkCreatedAt = info.createdAt
                    } else {
                        all[index].forkParentID = nil
                        all[index].forkParentTitle = nil
                        all[index].forkPrompt = nil
                        all[index].forkCreatedAt = nil
                    }
                }

                all.sort { $0.updated > $1.updated }
                let everything = all
                let visible = project.map { path in
                    everything.filter { $0.cwd == path }
                } ?? everything
                self.saveSessionCache()

                DispatchQueue.main.async {
                    self.allSessions = everything
                    self.sessions = visible
                    self.loadingSessions = false
                    if let selected = self.selectedSession,
                       !everything.contains(where: { $0.id == selected.id }) {
                        self.stopLiveUpdates(clear: true)
                        self.selectedSession = nil
                        self.timeline = nil
                        self.selectedNodeID = nil
                    }
                    if let pending = self.pendingSessionID {
                        self.pendingSessionID = nil
                        if let match = everything.first(where: { $0.id == pending }) {
                            self.selectSession(match)
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.loadingSessions = false
                    self.applyError(error)
                }
            }
        }
    }

    private func saveSessionCache() {
        let snapshot = sessionCache
        let url = cacheURL
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }

    func selectSession(_ session: SessionSummary) {
        stopLiveUpdates(clear: true)
        selectedSession = session
        selectedNodeID = nil
        artifactsUserToggled = false
        artifactsVisible = false
        usage = nil
        terminalStatus = TerminalScreenStatus()
        loadingUsage = false
        clearArtifacts()
        loadTimeline(session)
        startStatusTimer()
        loadUsage(session)
    }

    func loadTimeline(_ session: SessionSummary) {
        stopLiveUpdates(clear: true)
        loadingTimeline = true
        timeline = nil
        liveNodes = []
        if session.active == true {
            loadLiveTranscript(session)
        } else {
            loadHistoryTranscript(session)
        }
        rebuildArtifacts()
    }

    private func loadHistoryTranscript(_ session: SessionSummary) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: TimelineResponse = try self.query.decode(
                    TimelineResponse.self,
                    operation: "timeline",
                    arguments: [session.file]
                )
                DispatchQueue.main.async {
                    guard self.selectedSession?.id == session.id else { return }
                    self.timeline = response
                    self.loadingTimeline = false
                    self.selectedNodeID = nil
                    self.rebuildArtifacts()
                }
            } catch {
                DispatchQueue.main.async {
                    self.loadingTimeline = false
                    self.applyError(error)
                }
            }
        }
    }

    private func loadLiveTranscript(_ session: SessionSummary) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: SessionTailResponse = try self.query.decode(
                    SessionTailResponse.self,
                    operation: "session_tail",
                    arguments: [session.file, "0"]
                )
                DispatchQueue.main.async {
                    guard self.selectedSession?.id == session.id else { return }
                    self.liveNodes = response.nodes
                    self.liveOffset = response.offset
                    self.liveSize = response.size
                    self.live = response.active == true
                    self.loadingTimeline = false
                    self.selectedNodeID = nil
                    if self.live {
                        self.startLiveTimer(session)
                    }
                    self.rebuildArtifacts()
                }
            } catch {
                DispatchQueue.main.async {
                    self.loadingTimeline = false
                    self.applyError(error)
                }
            }
        }
    }

    private func startLiveTimer(_ session: SessionSummary) {
        liveTimer?.invalidate()
        screenTimer?.invalidate()
        liveSessionID = session.id
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollLiveTranscript()
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer

        let screen = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.pollScreen()
        }
        RunLoop.main.add(screen, forMode: .common)
        screenTimer = screen

        usageTimer?.invalidate()
        let usage = Timer(timeInterval: 8.0, repeats: true) { [weak self] _ in
            guard let self = self, let session = self.selectedSession else { return }
            self.loadUsage(session)
        }
        RunLoop.main.add(usage, forMode: .common)
        usageTimer = usage
    }

    private func pollScreen() {
        guard live, let sessionID = liveSessionID else { return }
        guard generatingProvider?(sessionID) == true else {
            if !streamingScreen.isEmpty {
                streamingScreen = ""
            }
            return
        }
        let text = screenProvider?(sessionID) ?? ""
        if text != streamingScreen {
            streamingScreen = text
        }
    }

    private func pollLiveTranscript() {
        guard live,
              !livePollInFlight,
              let session = selectedSession,
              session.id == liveSessionID else { return }
        livePollInFlight = true
        let offset = liveOffset
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: SessionTailResponse = try self.query.decode(
                    SessionTailResponse.self,
                    operation: "session_tail",
                    arguments: [session.file, String(offset)]
                )
                DispatchQueue.main.async {
                    self.livePollInFlight = false
                    guard self.liveSessionID == session.id else { return }
                    self.liveOffset = response.offset
                    self.liveSize = response.size
                    if response.reset == true {
                        self.liveNodes = response.nodes
                    } else if !response.nodes.isEmpty {
                        self.liveNodes.append(contentsOf: response.nodes)
                        if self.liveNodes.count > 3000 {
                            self.liveNodes = Array(self.liveNodes.suffix(3000))
                        }
                        if response.nodes.contains(where: { $0.kind == "tool" }) {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                                self?.rebuildArtifacts()
                            }
                        }
                    }
                    if response.active != true {
                        self.stopLiveUpdates(clear: false)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.livePollInFlight = false
                }
            }
        }
    }

    func stopLiveUpdates(clear: Bool = true) {
        liveTimer?.invalidate()
        liveTimer = nil
        screenTimer?.invalidate()
        screenTimer = nil
        usageTimer?.invalidate()
        usageTimer = nil
        livePollInFlight = false
        liveSessionID = nil
        live = false
        streamingScreen = ""
        if clear {
            liveNodes = []
            liveSize = 0
        }
    }

    func startStatusUpdates() {
        startStatusTimer()
        if let session = selectedSession {
            loadUsage(session)
        }
    }

    func stopStatusUpdates() {
        statusTimer?.invalidate()
        statusTimer = nil
    }

    func resumeLiveIfNeeded() {
        guard let session = selectedSession,
              session.active == true,
              liveSessionID == nil else { return }
        live = true
        startLiveTimer(session)
    }

    // MARK: - Session status

    private func startStatusTimer() {
        statusTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshTerminalStatus()
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
        refreshTerminalStatus()
    }

    func refreshTerminalStatus() {
        guard let session = selectedSession else {
            terminalStatus = TerminalScreenStatus()
            return
        }
        if let status = statusProvider?(session.id) {
            terminalStatus = status
        } else if terminalStatus.model == nil, !session.model.isEmpty {
            terminalStatus.model = session.model
        }
    }

    private func loadUsage(_ session: SessionSummary) {
        guard !usageInFlight else { return }
        usageInFlight = true
        loadingUsage = true
        let sessionID = session.id
        DispatchQueue.global(qos: .utility).async {
            do {
                let response: SessionUsage = try self.usageQuery.decode(
                    SessionUsage.self,
                    operation: "session_usage",
                    arguments: [session.file]
                )
                DispatchQueue.main.async {
                    self.usageInFlight = false
                    guard self.selectedSession?.id == sessionID else { return }
                    self.loadingUsage = false
                    self.usage = response
                }
            } catch {
                DispatchQueue.main.async {
                    self.usageInFlight = false
                    guard self.selectedSession?.id == sessionID else { return }
                    self.loadingUsage = false
                }
            }
        }
    }

    // MARK: - Artifacts

    func toggleArtifacts() {
        artifactsVisible.toggle()
        artifactsUserToggled = true
    }

    private func clearArtifacts() {
        artifactToken = UUID()
        artifacts = []
        artifactsTruncated = false
        loadingArtifacts = false
        selectedArtifact = nil
        artifactImage = nil
        artifactText = nil
        artifactError = nil
        artifactLoading = false
    }

    /// Artifacts are exactly the files the AI wrote or edited in this session.
    /// Paths come from the transcript nodes the panel already polls, so no
    /// recursive directory scan or extra VM query is needed.
    func rebuildArtifacts() {
        guard let session = selectedSession else {
            clearArtifacts()
            return
        }
        let nodes = live ? liveNodes : (timeline?.nodes ?? [])
        var lastIndex: [String: Int] = [:]
        for (index, node) in nodes.enumerated() {
            guard node.kind == "tool" else { continue }
            let tool = node.toolName.lowercased()
            guard tool == "write" || tool == "edit" || tool == "multiedit" || tool == "notebookedit" else {
                continue
            }
            let path = node.toolSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard path.hasPrefix("/") else { continue }
            lastIndex[path] = index
        }
        let ordered = lastIndex.sorted { $0.value > $1.value }.map(\.key)
        guard !ordered.isEmpty else {
            artifacts = []
            artifactsTruncated = false
            loadingArtifacts = false
            if selectedArtifact != nil {
                selectedArtifact = nil
                artifactImage = nil
                artifactText = nil
                artifactError = nil
            }
            return
        }

        if artifacts.isEmpty {
            loadingArtifacts = true
        }
        let sessionID = session.id
        DispatchQueue.global(qos: .utility).async {
            var files: [ArtifactFile] = []
            for path in ordered {
                let host = VMPathMapper.hostPath(forVMPath: path)
                var size = 0
                var mtime = 0.0
                if let host = host {
                    guard let attributes = try? FileManager.default.attributesOfItem(atPath: host) else {
                        continue
                    }
                    size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                }
                files.append(
                    ArtifactFile(
                        path: path,
                        name: (path as NSString).lastPathComponent,
                        kind: Self.artifactKind(for: path),
                        size: size,
                        mtime: mtime,
                        hostPath: host
                    )
                )
            }
            DispatchQueue.main.async {
                guard self.selectedSession?.id == sessionID else { return }
                self.loadingArtifacts = false
                self.artifacts = files
                self.artifactsTruncated = false
                if !self.artifactsUserToggled {
                    self.artifactsVisible = !files.isEmpty
                }
                let stillPresent = self.selectedArtifact.map { selected in
                    files.contains { $0.path == selected.path }
                } ?? false
                if !stillPresent {
                    if let first = files.first(where: { $0.isImage || $0.isText }) {
                        self.selectArtifact(first)
                    } else {
                        self.selectedArtifact = nil
                        self.artifactImage = nil
                        self.artifactText = nil
                        self.artifactError = nil
                    }
                }
            }
        }
    }

    private static func artifactKind(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif", "heic", "heif", "ico", "icns"].contains(ext) {
            return "image"
        }
        if ext == "pdf" { return "pdf" }
        if [
            "txt", "md", "markdown", "json", "jsonl", "yaml", "yml", "toml",
            "csv", "tsv", "log", "xml", "html", "htm", "css", "scss", "sass",
            "less", "js", "mjs", "cjs", "ts", "tsx", "jsx", "vue", "svelte",
            "py", "swift", "m", "mm", "c", "h", "cpp", "hpp", "java", "kt",
            "go", "rs", "rb", "php", "sql", "sh", "zsh", "bash", "fish",
            "env", "ini", "cfg", "conf", "plist", "lock", "svg", "graphql",
            "proto", "diff", "patch"
        ].contains(ext) {
            return "text"
        }
        return "file"
    }

    func selectArtifact(_ file: ArtifactFile) {
        selectedArtifact = file
        artifactToken = UUID()
        let token = artifactToken
        artifactImage = nil
        artifactText = nil
        artifactError = nil
        artifactLoading = true
        guard let session = selectedSession else {
            artifactLoading = false
            return
        }
        if let hostPath = file.hostPath {
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let attributes = try FileManager.default.attributesOfItem(atPath: hostPath)
                    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    guard size <= 8 * 1024 * 1024 else {
                        throw QueryError(message: "文件过大，无法预览")
                    }
                    let data = try Data(contentsOf: URL(fileURLWithPath: hostPath))
                    DispatchQueue.main.async {
                        guard self.artifactToken == token,
                              self.selectedArtifact?.path == file.path else { return }
                        self.artifactLoading = false
                        if file.isImage {
                            if let image = NSImage(data: data) {
                                self.artifactImage = image
                            } else {
                                self.artifactError = "无法解码这张图片"
                            }
                        } else if let text = String(data: data, encoding: .utf8) {
                            self.artifactText = text.count > 300000
                                ? String(text.prefix(300000))
                                : text
                        } else {
                            self.artifactError = "二进制文件，暂不支持预览"
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard self.artifactToken == token else { return }
                        self.artifactLoading = false
                        self.artifactError = error.localizedDescription
                    }
                }
            }
            return
        }
        let root = session.cwd ?? VMHelper.guestHome
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: ArtifactContentResponse = try self.artifactQuery.decode(
                    ArtifactContentResponse.self,
                    operation: "artifact_read",
                    arguments: [file.path, root, "8388608"]
                )
                DispatchQueue.main.async {
                    guard self.artifactToken == token,
                          self.selectedArtifact?.path == file.path else { return }
                    self.artifactLoading = false
                    if let base64 = response.base64, let data = Data(base64Encoded: base64) {
                        if response.kind == "image" {
                            if let image = NSImage(data: data) {
                                self.artifactImage = image
                            } else {
                                self.artifactError = "无法解码这张图片"
                            }
                        } else {
                            self.artifactError = "该类型暂不支持内嵌预览"
                        }
                    } else if let text = response.text {
                        self.artifactText = text
                    } else {
                        self.artifactError = "无法读取内容"
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.artifactToken == token else { return }
                    self.artifactLoading = false
                    self.artifactError = error.localizedDescription
                }
            }
        }
    }

    /// After sending a prompt the transcript becomes active asynchronously.
    /// Retry the live switch and artifact refresh a few times.
    func activateLiveSoon() {
        guard let session = selectedSession else { return }
        var updated = session
        updated.active = true
        selectedSession = updated
        for delay in [1.2, 3.0, 6.0, 10.0, 15.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self,
                      let current = self.selectedSession,
                      current.id == session.id else { return }
                if self.liveSessionID == nil {
                    self.loadLiveTranscript(current)
                }
                self.rebuildArtifacts()
            }
        }
    }

    func toggleFavorite(_ path: String) {
        let value = !meta.favorite(for: path)
        meta.setFavorite(path, value)
        projects = projects.map { row in
            guard row.path == path else { return row }
            return ProjectRow(
                path: row.path,
                name: row.name,
                sessionCount: row.sessionCount,
                lastActivity: row.lastActivity,
                hostPath: row.hostPath,
                favorite: value,
                manual: row.manual
            )
        }
        projects.sort { lhs, rhs in
            if lhs.favorite != rhs.favorite { return lhs.favorite && !rhs.favorite }
            if lhs.lastActivity != rhs.lastActivity { return lhs.lastActivity > rhs.lastActivity }
            return lhs.name.lowercased() < rhs.name.lowercased()
        }
    }

    func addProject(path rawPath: String, completion: @escaping (String?) -> Void) {
        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, path.hasPrefix("/") else {
            completion("请输入绝对路径")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: PathExistsResponse = try self.query.decode(
                    PathExistsResponse.self,
                    operation: "path_exists",
                    arguments: [path]
                )
                guard response.exists else {
                    DispatchQueue.main.async { completion("目录不存在") }
                    return
                }
                DispatchQueue.main.async {
                    self.meta.addManual(path)
                    self.expandedProjects.insert(path)
                    self.selectedProjectPath = path
                    self.refreshProjects()
                    self.selectProject(path)
                    completion(nil)
                }
            } catch {
                DispatchQueue.main.async { completion(error.localizedDescription) }
            }
        }
    }

    func removeProject(_ path: String) {
        meta.remove(path)
        if selectedProjectPath == path {
            selectedProjectPath = nil
            selectedSession = nil
            timeline = nil
        }
        refreshProjects()
    }

    func deleteSelectedSession(completion: @escaping (String?) -> Void) {
        guard let session = selectedSession else {
            completion("没有选中的会话")
            return
        }
        if session.active == true {
            completion("会话正在运行，请先关闭对应面板")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try self.query.decode(
                    DeleteResponse.self,
                    operation: "delete_session",
                    arguments: [session.file]
                )
                DispatchQueue.main.async {
                    ForkStore.shared.remove(forkID: session.id)
                    self.stopLiveUpdates(clear: true)
                    self.selectedSession = nil
                    self.timeline = nil
                    self.selectedNodeID = nil
                    self.loadSessions()
                    completion(nil)
                }
            } catch {
                DispatchQueue.main.async { completion(error.localizedDescription) }
            }
        }
    }

    func gitStatus(for path: String, completion: @escaping (String?, String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: GitStatusResponse = try self.query.decode(
                    GitStatusResponse.self,
                    operation: "git_status",
                    arguments: [path]
                )
                DispatchQueue.main.async {
                    if response.code == 0 {
                        completion(response.status, nil)
                    } else {
                        completion(nil, response.stderr.isEmpty ? "git 返回 \(response.code)" : response.stderr)
                    }
                }
            } catch {
                DispatchQueue.main.async { completion(nil, error.localizedDescription) }
            }
        }
    }

    func runFullTextSearch(completion: @escaping (String?) -> Void) {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            completion("请输入搜索词")
            return
        }
        guard !fullTextSearching else { return }
        fullTextSearching = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: SearchResponse = try self.query.decode(
                    SearchResponse.self,
                    operation: "search",
                    arguments: [term]
                )
                DispatchQueue.main.async {
                    self.searchMatches = response.matches
                    self.fullTextSearching = false
                    completion(nil)
                }
            } catch {
                DispatchQueue.main.async {
                    self.fullTextSearching = false
                    completion(error.localizedDescription)
                }
            }
        }
    }

    func openSearchMatch(_ match: SearchMatch) {
        pendingSessionID = match.sessionId
        if selectedProjectPath != match.cwd {
            selectedProjectPath = match.cwd
            selectedSession = nil
            timeline = nil
            selectedNodeID = nil
        }
        loadSessions()
    }

    func setAlias(_ alias: String, for session: SessionSummary) {
        AliasStore.shared.setAlias(alias, for: session.id)
    }

    func forkAtNode(
        _ session: SessionSummary,
        node: TimelineNode,
        completion: @escaping (SessionSummary?, String?) -> Void
    ) {
        let nodeID = node.uuid ?? node.id
        guard !nodeID.isEmpty else {
            completion(nil, "该节点没有可用的 uuid")
            return
        }
        guard forkingNodeID == nil else { return }
        forkingNodeID = node.id

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: ForkSessionResponse = try self.query.decode(
                    ForkSessionResponse.self,
                    operation: "fork_session_at",
                    arguments: [session.file, nodeID]
                )
                DispatchQueue.main.async {
                    self.forkingNodeID = nil
                    ForkStore.shared.record(
                        forkID: response.session.id,
                        parentID: session.id,
                        parentTitle: session.title,
                        prompt: node.text
                    )
                    var forked = response.session
                    if let info = ForkStore.shared.info(for: forked.id) {
                        forked.forkParentID = info.parentID
                        forked.forkParentTitle = info.parentTitle
                        forked.forkPrompt = info.prompt
                        forked.forkCreatedAt = info.createdAt
                    }
                    self.collapsedForkParents.remove(session.id)
                    self.sessions.removeAll { $0.id == forked.id }
                    self.sessions.insert(forked, at: 0)
                    completion(forked, nil)
                }
            } catch {
                DispatchQueue.main.async {
                    self.forkingNodeID = nil
                    completion(nil, error.localizedDescription)
                }
            }
        }
    }

    func createWorktree(
        repo: String,
        branch: String,
        path: String,
        completion: @escaping (String?, String?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response: WorktreeResponse = try self.query.decode(
                    WorktreeResponse.self,
                    operation: "worktree_add",
                    arguments: [repo, branch, path]
                )
                DispatchQueue.main.async { completion(response.path, nil) }
            } catch {
                DispatchQueue.main.async { completion(nil, error.localizedDescription) }
            }
        }
    }
}
