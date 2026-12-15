import Foundation
import Combine

enum SplitAxis: String, Codable {
    case horizontal
    case vertical
}

struct PaneConfig: Codable, Equatable {
    var cwd: String = VMHelper.guestHome
    var resumeID: String = ""
    var skipPermissions: Bool = true
}

struct FindRequest: Equatable {
    let paneID: UUID
    let nonce: Int
}

final class PaneNode: Codable, Identifiable {
    enum Kind: String, Codable {
        case pane
        case split
    }

    let id: UUID
    var kind: Kind
    var config: PaneConfig?
    var axis: SplitAxis?
    var first: PaneNode?
    var second: PaneNode?

    init(
        id: UUID = UUID(),
        kind: Kind,
        config: PaneConfig? = nil,
        axis: SplitAxis? = nil,
        first: PaneNode? = nil,
        second: PaneNode? = nil
    ) {
        self.id = id
        self.kind = kind
        self.config = config
        self.axis = axis
        self.first = first
        self.second = second
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, config, axis, first, second
    }

    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        config = try container.decodeIfPresent(PaneConfig.self, forKey: .config)
        axis = try container.decodeIfPresent(SplitAxis.self, forKey: .axis)
        first = try container.decodeIfPresent(PaneNode.self, forKey: .first)
        second = try container.decodeIfPresent(PaneNode.self, forKey: .second)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(config, forKey: .config)
        try container.encodeIfPresent(axis, forKey: .axis)
        try container.encodeIfPresent(first, forKey: .first)
        try container.encodeIfPresent(second, forKey: .second)
    }

    static func pane(_ config: PaneConfig = PaneConfig()) -> PaneNode {
        PaneNode(kind: .pane, config: config)
    }

    static func split(_ axis: SplitAxis, _ first: PaneNode, _ second: PaneNode) -> PaneNode {
        PaneNode(kind: .split, axis: axis, first: first, second: second)
    }

    func paneIDs() -> [UUID] {
        switch kind {
        case .pane:
            return [id]
        case .split:
            return (first?.paneIDs() ?? []) + (second?.paneIDs() ?? [])
        }
    }

    func contains(_ paneID: UUID) -> Bool {
        if id == paneID { return true }
        return (first?.contains(paneID) ?? false) || (second?.contains(paneID) ?? false)
    }

    func config(for paneID: UUID) -> PaneConfig? {
        if kind == .pane, id == paneID { return config }
        return first?.config(for: paneID) ?? second?.config(for: paneID)
    }

    func updateConfig(for paneID: UUID, _ config: PaneConfig) -> PaneNode {
        if kind == .pane, id == paneID {
            return PaneNode(id: id, kind: .pane, config: config)
        }
        var updatedFirst = first
        var updatedSecond = second
        if let f = first, f.contains(paneID) {
            updatedFirst = f.updateConfig(for: paneID, config)
        }
        if let s = second, s.contains(paneID) {
            updatedSecond = s.updateConfig(for: paneID, config)
        }
        return PaneNode(
            id: id,
            kind: kind,
            config: self.config,
            axis: axis,
            first: updatedFirst,
            second: updatedSecond
        )
    }

    func splitting(_ paneID: UUID, axis: SplitAxis, newPane: PaneNode) -> PaneNode {
        if kind == .pane, id == paneID {
            return .split(axis, self, newPane)
        }
        var updatedFirst = first
        var updatedSecond = second
        if let f = first, f.contains(paneID) {
            updatedFirst = f.splitting(paneID, axis: axis, newPane: newPane)
        }
        if let s = second, s.contains(paneID) {
            updatedSecond = s.splitting(paneID, axis: axis, newPane: newPane)
        }
        return PaneNode(
            id: id,
            kind: kind,
            config: self.config,
            axis: axis,
            first: updatedFirst,
            second: updatedSecond
        )
    }

    func removing(_ paneID: UUID) -> PaneNode? {
        if kind == .pane {
            return id == paneID ? nil : self
        }
        let updatedFirst = first?.removing(paneID)
        let updatedSecond = second?.removing(paneID)
        if updatedFirst == nil { return updatedSecond }
        if updatedSecond == nil { return updatedFirst }
        return PaneNode(
            id: id,
            kind: .split,
            config: nil,
            axis: axis,
            first: updatedFirst,
            second: updatedSecond
        )
    }

    func node(for paneID: UUID) -> PaneNode? {
        if id == paneID { return self }
        return first?.node(for: paneID) ?? second?.node(for: paneID)
    }

    func inserting(_ node: PaneNode, at targetID: UUID, axis: SplitAxis, before: Bool) -> PaneNode? {
        if kind == .pane, id == targetID {
            return .split(axis, before ? node : self, before ? self : node)
        }
        var updatedFirst = first
        var updatedSecond = second
        var changed = false
        if let f = first, f.contains(targetID) {
            updatedFirst = f.inserting(node, at: targetID, axis: axis, before: before)
            changed = true
        } else if let s = second, s.contains(targetID) {
            updatedSecond = s.inserting(node, at: targetID, axis: axis, before: before)
            changed = true
        }
        guard changed else { return nil }
        return PaneNode(
            id: id,
            kind: .split,
            config: nil,
            axis: axis,
            first: updatedFirst,
            second: updatedSecond
        )
    }
}

struct WorkspaceTab: Identifiable, Codable {
    var id: UUID
    var title: String
    var root: PaneNode
}

struct WorkspaceSnapshot: Codable {
    var tabs: [WorkspaceTab]
    var selectedTabID: UUID
}

enum WorkspaceStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
    }

    static var fileURL: URL {
        directory.appendingPathComponent("workspace.json")
    }

    static func load() -> WorkspaceSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data)
    }

    static func save(_ snapshot: WorkspaceSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

final class WorkspaceModel: ObservableObject {
    static weak var primary: WorkspaceModel?

    private final class WeakModel {
        weak var value: WorkspaceModel?
        init(_ value: WorkspaceModel) {
            self.value = value
        }
    }

    private static var registry: [WeakModel] = []

    static func register(_ model: WorkspaceModel) {
        registry.removeAll { $0.value == nil }
        if !registry.contains(where: { $0.value === model }) {
            registry.append(WeakModel(model))
        }
    }

    static func allTerminalSession(forSessionID sessionID: String) -> VMTerminalSession? {
        registry.removeAll { $0.value == nil }
        for entry in registry {
            if let session = entry.value?.terminalSession(forSessionID: sessionID) {
                return session
            }
        }
        return nil
    }

    static func allTerminalStatus(forSessionID sessionID: String) -> TerminalScreenStatus? {
        allTerminalSession(forSessionID: sessionID)?.screenStatus()
    }

    @Published private(set) var tabs: [WorkspaceTab] = []
    @Published private(set) var selectedTabID = UUID()
    @Published private(set) var focusedPaneID: UUID?
    @Published private(set) var findRequest: FindRequest?

    private var sessions: [UUID: VMTerminalSession] = [:]
    @Published private var prefillByPane: [UUID: String] = [:]
    @Published private var paneTitles: [UUID: String] = [:]
    private var persistenceEnabled = false
    var allowsTabWindows = true
    private var saveWorkItem: DispatchWorkItem?
    private var nextTabNumber = 1
    private var findNonce = 0
    private static var instanceCount = 0

    init() {
        WorkspaceModel.instanceCount += 1
        persistenceEnabled = WorkspaceModel.instanceCount == 1
        if persistenceEnabled {
            WorkspaceModel.primary = self
        }

        if persistenceEnabled, let snapshot = WorkspaceStore.load(), !snapshot.tabs.isEmpty {
            tabs = snapshot.tabs
            selectedTabID = snapshot.tabs.contains(where: { $0.id == snapshot.selectedTabID })
                ? snapshot.selectedTabID
                : snapshot.tabs[0].id
            nextTabNumber = tabs.count + 1
        } else {
            let tab = WorkspaceTab(id: UUID(), title: "终端 1", root: .pane())
            tabs = [tab]
            selectedTabID = tab.id
            nextTabNumber = 2
        }
        focusedPaneID = selectedTab?.root.paneIDs().first
        WorkspaceModel.register(self)
    }

    init(detached: DetachedSession) {
        persistenceEnabled = false
        let config = PaneConfig(
            cwd: detached.cwd,
            resumeID: detached.resumeID,
            skipPermissions: detached.skipPermissions
        )
        let pane = PaneNode.pane(config)
        let trimmed = detached.title.count > 30
            ? String(detached.title.prefix(30)) + "…"
            : detached.title
        let tab = WorkspaceTab(
            id: UUID(),
            title: trimmed.isEmpty ? "会话" : trimmed,
            root: pane
        )
        tabs = [tab]
        selectedTabID = tab.id
        focusedPaneID = pane.id

        let session = session(for: pane.id)
        if detached.mode == "continue" {
            session.continueLast(cwd: detached.cwd, skipPermissions: detached.skipPermissions)
        } else {
            session.resume(id: detached.resumeID, cwd: detached.cwd, skipPermissions: detached.skipPermissions)
        }
        WorkspaceModel.register(self)
    }

    init(
        detachedTab tab: WorkspaceTab,
        sessions adoptedSessions: [UUID: VMTerminalSession],
        titles: [UUID: String],
        prefills: [UUID: String]
    ) {
        persistenceEnabled = false
        allowsTabWindows = false
        tabs = [tab]
        selectedTabID = tab.id
        focusedPaneID = tab.root.paneIDs().first
        sessions = adoptedSessions
        paneTitles = titles
        prefillByPane = prefills
        WorkspaceModel.register(self)
    }

    var selectedTab: WorkspaceTab? {
        tabs.first { $0.id == selectedTabID }
    }

    func config(for paneID: UUID) -> PaneConfig? {
        tabs.compactMap { $0.root.config(for: paneID) }.first
    }

    func session(for paneID: UUID) -> VMTerminalSession {
        if let existing = sessions[paneID] { return existing }
        let created = VMTerminalSession()
        sessions[paneID] = created
        return created
    }

    func terminalSession(forSessionID sessionID: String) -> VMTerminalSession? {
        for tab in tabs {
            for paneID in tab.root.paneIDs() {
                guard let session = sessions[paneID] else { continue }
                if session.sessionID == sessionID {
                    return session
                }
                if tab.root.config(for: paneID)?.resumeID == sessionID {
                    return session
                }
            }
        }
        return nil
    }

    private struct SessionLocation {
        let tabID: UUID
        let paneID: UUID
        let session: VMTerminalSession
    }

    private func locateSession(_ sessionID: String) -> SessionLocation? {
        for tab in tabs {
            for paneID in tab.root.paneIDs() {
                guard let session = sessions[paneID], session.sessionID == sessionID else { continue }
                return SessionLocation(tabID: tab.id, paneID: paneID, session: session)
            }
        }
        for tab in tabs {
            for paneID in tab.root.paneIDs() {
                guard let session = sessions[paneID],
                      tab.root.config(for: paneID)?.resumeID == sessionID else { continue }
                return SessionLocation(tabID: tab.id, paneID: paneID, session: session)
            }
        }
        return nil
    }

    @discardableResult
    func revealSession(_ sessionID: String) -> Bool {
        guard let located = locateSession(sessionID) else { return false }
        selectTab(located.tabID)
        focus(located.paneID)
        DispatchQueue.main.async {
            located.session.terminalView.window?.makeFirstResponder(located.session.terminalView)
        }
        return true
    }

    /// Finds the session's existing pane (revealing it) or opens a resumed tab.
    /// Ended panes are restarted so the caller can immediately send input.
    func ensureSession(_ summary: SessionSummary) -> VMTerminalSession {
        let cwd = summary.cwd ?? VMHelper.guestHome
        if let located = locateSession(summary.id) {
            selectTab(located.tabID)
            focus(located.paneID)
            if !located.session.running {
                located.session.resume(id: summary.id, cwd: cwd, skipPermissions: true)
            }
            return located.session
        }
        return openResume(summary)
    }

    @discardableResult
    func sendPrompt(_ summary: SessionSummary, text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let session = ensureSession(summary)
        session.sendPrompt(trimmed)
        return true
    }

    func screenSnapshot(forSessionID sessionID: String) -> String? {
        terminalSession(forSessionID: sessionID)?.screenSnapshot()
    }

    func paneConfig(forSessionID sessionID: String) -> PaneConfig? {
        for tab in tabs {
            for paneID in tab.root.paneIDs() {
                if sessions[paneID]?.sessionID == sessionID {
                    return tab.root.config(for: paneID)
                }
                if tab.root.config(for: paneID)?.resumeID == sessionID {
                    return tab.root.config(for: paneID)
                }
            }
        }
        return nil
    }

    func screenIsGenerating(forSessionID sessionID: String) -> Bool {
        terminalSession(forSessionID: sessionID)?.screenIsGenerating() ?? false
    }

    func terminalStatus(forSessionID sessionID: String) -> TerminalScreenStatus? {
        terminalSession(forSessionID: sessionID)?.screenStatus()
    }

    func forceVisibleTerminalRepaints() {
        guard let tab = selectedTab else { return }
        for paneID in tab.root.paneIDs() {
            sessions[paneID]?.forceRepaint()
        }
    }

    func prefill(for paneID: UUID) -> String? {
        prefillByPane[paneID]
    }

    func clearPrefill(for paneID: UUID) {
        prefillByPane.removeValue(forKey: paneID)
    }

    func updateConfig(_ config: PaneConfig, for paneID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.root.contains(paneID) }) else { return }
        tabs[index].root = tabs[index].root.updateConfig(for: paneID, config)
        scheduleSave()
    }

    func focus(_ paneID: UUID?) {
        focusedPaneID = paneID
    }

    func focusSelectedTerminal() {
        guard let paneID = focusedPaneID ?? selectedTab?.root.paneIDs().first,
              let session = sessions[paneID],
              session.running else { return }
        DispatchQueue.main.async {
            session.terminalView.window?.makeFirstResponder(session.terminalView)
        }
    }

    func scrollFocusedTerminal(up: Bool) {
        guard let paneID = focusedPaneID ?? selectedTab?.root.paneIDs().first,
              let session = sessions[paneID],
              session.running else { return }
        if up {
            session.terminalView.pageUp()
        } else {
            session.terminalView.pageDown()
        }
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        selectedTabID = id
        focusedPaneID = selectedTab?.root.paneIDs().first
        scheduleSave()
    }

    func selectTab(index: Int) {
        guard index >= 1, index <= tabs.count else { return }
        selectTab(tabs[index - 1].id)
    }

    /// Moves every tab of a transient tab-window model back into this workspace,
    /// transferring the live terminal sessions without restarting them.
    @discardableResult
    func adoptTabs(from detached: WorkspaceModel) -> Bool {
        let adoptedTabs = detached.tabs
        guard !adoptedTabs.isEmpty else { return false }
        let paneIDs = adoptedTabs.flatMap { $0.root.paneIDs() }

        var adoptedSessions: [UUID: VMTerminalSession] = [:]
        var adoptedTitles: [UUID: String] = [:]
        var adoptedPrefills: [UUID: String] = [:]
        for paneID in paneIDs {
            if let session = detached.sessions[paneID] {
                adoptedSessions[paneID] = session
            }
            if let title = detached.paneTitles[paneID] {
                adoptedTitles[paneID] = title
            }
            if let prefill = detached.prefillByPane[paneID] {
                adoptedPrefills[paneID] = prefill
            }
        }

        detached.tabs = []
        detached.selectedTabID = UUID()
        detached.focusedPaneID = nil
        for paneID in paneIDs {
            detached.sessions.removeValue(forKey: paneID)
            detached.paneTitles.removeValue(forKey: paneID)
            detached.prefillByPane.removeValue(forKey: paneID)
        }

        for tab in adoptedTabs where !tabs.contains(where: { $0.id == tab.id }) {
            tabs.append(tab)
        }
        for (paneID, session) in adoptedSessions {
            sessions[paneID] = session
        }
        for (paneID, title) in adoptedTitles {
            paneTitles[paneID] = title
        }
        for (paneID, prefill) in adoptedPrefills {
            prefillByPane[paneID] = prefill
        }

        if let first = adoptedTabs.first {
            selectedTabID = first.id
            focusedPaneID = first.root.paneIDs().first
        }
        scheduleSave()
        return true
    }
    /// Moves a tab and its live terminal sessions into a new transient model
    /// that can be hosted in its own window. No Claude process is restarted.
    func detachTabToWindow(_ tabID: UUID) -> (model: WorkspaceModel, title: String)? {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return nil }
        let tab = tabs[index]
        let paneIDs = tab.root.paneIDs()

        var adoptedSessions: [UUID: VMTerminalSession] = [:]
        var adoptedTitles: [UUID: String] = [:]
        var adoptedPrefills: [UUID: String] = [:]
        for paneID in paneIDs {
            if let session = sessions[paneID] {
                adoptedSessions[paneID] = session
            }
            if let title = paneTitles[paneID] {
                adoptedTitles[paneID] = title
            }
            if let prefill = prefillByPane[paneID] {
                adoptedPrefills[paneID] = prefill
            }
        }

        tabs.remove(at: index)
        for paneID in paneIDs {
            sessions.removeValue(forKey: paneID)
            paneTitles.removeValue(forKey: paneID)
            prefillByPane.removeValue(forKey: paneID)
        }

        if tabs.isEmpty {
            let fresh = WorkspaceTab(id: UUID(), title: "终端 \(nextTabNumber)", root: .pane())
            nextTabNumber += 1
            tabs = [fresh]
            selectedTabID = fresh.id
            focusedPaneID = fresh.root.paneIDs().first
        } else if selectedTabID == tabID || !tabs.contains(where: { $0.id == selectedTabID }) {
            let nextIndex = min(index, tabs.count - 1)
            selectedTabID = tabs[nextIndex].id
            focusedPaneID = tabs[nextIndex].root.paneIDs().first
        }
        scheduleSave()

        let model = WorkspaceModel(
            detachedTab: tab,
            sessions: adoptedSessions,
            titles: adoptedTitles,
            prefills: adoptedPrefills
        )
        return (model, tab.title)
    }

    func newTab() {
        let tab = WorkspaceTab(id: UUID(), title: "终端 \(nextTabNumber)", root: .pane())
        nextTabNumber += 1
        tabs.append(tab)
        selectedTabID = tab.id
        focusedPaneID = tab.root.paneIDs().first
        scheduleSave()
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs[index]
        for paneID in tab.root.paneIDs() {
            prefillByPane.removeValue(forKey: paneID)
            paneTitles.removeValue(forKey: paneID)
            if let session = sessions.removeValue(forKey: paneID) {
                session.stop()
            }
        }
        tabs.remove(at: index)

        if tabs.isEmpty {
            let fresh = WorkspaceTab(id: UUID(), title: "终端 \(nextTabNumber)", root: .pane())
            nextTabNumber += 1
            tabs = [fresh]
            selectedTabID = fresh.id
            focusedPaneID = fresh.root.paneIDs().first
        } else if selectedTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            selectedTabID = tabs[nextIndex].id
            focusedPaneID = tabs[nextIndex].root.paneIDs().first
        }
        scheduleSave()
    }

    func tabHasRunningSessions(_ id: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }) else { return false }
        return tab.root.paneIDs().contains { sessions[$0]?.running == true }
    }

    func splitFocused(axis: SplitAxis) {
        let paneID = focusedPaneID ?? selectedTab?.root.paneIDs().first
        guard let paneID = paneID else { return }
        split(paneID: paneID, axis: axis)
    }

    func split(paneID: UUID, axis: SplitAxis) {
        guard let index = tabs.firstIndex(where: { $0.root.contains(paneID) }) else { return }
        let base = tabs[index].root.config(for: paneID) ?? PaneConfig()
        let newConfig = PaneConfig(cwd: base.cwd, resumeID: "", skipPermissions: base.skipPermissions)
        let newPane = PaneNode.pane(newConfig)
        tabs[index].root = tabs[index].root.splitting(paneID, axis: axis, newPane: newPane)
        focusedPaneID = newPane.id
        scheduleSave()
    }

    func closeFocusedPane() {
        let paneID = focusedPaneID ?? selectedTab?.root.paneIDs().first
        guard let paneID = paneID else { return }
        close(paneID: paneID)
    }

    func requestFind() {
        guard let paneID = focusedPaneID ?? selectedTab?.root.paneIDs().first else { return }
        findNonce += 1
        findRequest = FindRequest(paneID: paneID, nonce: findNonce)
    }

    func movePane(_ sourceID: UUID, onto targetID: UUID, axis: SplitAxis, before: Bool) {
        guard sourceID != targetID,
              let index = tabs.firstIndex(where: { $0.root.contains(sourceID) }),
              tabs[index].root.contains(targetID),
              tabs[index].root.paneIDs().count > 1,
              let sourceNode = tabs[index].root.node(for: sourceID),
              sourceNode.kind == .pane,
              let stripped = tabs[index].root.removing(sourceID),
              let inserted = stripped.inserting(sourceNode, at: targetID, axis: axis, before: before)
        else { return }
        tabs[index].root = inserted
        focusedPaneID = sourceID
        scheduleSave()
    }

    func close(paneID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.root.contains(paneID) }) else { return }
        prefillByPane.removeValue(forKey: paneID)
        paneTitles.removeValue(forKey: paneID)
        if let session = sessions.removeValue(forKey: paneID) {
            session.stop()
        }

        if let newRoot = tabs[index].root.removing(paneID) {
            tabs[index].root = newRoot
            if focusedPaneID == paneID {
                focusedPaneID = newRoot.paneIDs().first
            }
            scheduleSave()
        } else {
            closeTab(tabs[index].id)
        }
    }

    func paneTitle(_ paneID: UUID) -> String {
        if let custom = paneTitles[paneID], !custom.isEmpty {
            return custom
        }
        if let session = sessions[paneID], !session.title.isEmpty, session.title != "终端" {
            return session.title
        }
        if let config = config(for: paneID) {
            let name = URL(fileURLWithPath: config.cwd).lastPathComponent
            return name.isEmpty ? "终端" : name
        }
        return "终端"
    }

    func openNewSession(cwd: String) {
        var config = PaneConfig()
        config.cwd = cwd
        config.skipPermissions = true
        openTerminalTab(title: "新会话", config: config) { session in
            session.startNew(cwd: cwd, skipPermissions: true)
        }
    }

    func openContinue(cwd: String) {
        var config = PaneConfig()
        config.cwd = cwd
        config.skipPermissions = true
        openTerminalTab(title: "继续会话", config: config) { session in
            session.continueLast(cwd: cwd, skipPermissions: true)
        }
    }

    @discardableResult
    func openResume(_ summary: SessionSummary) -> VMTerminalSession {
        let cwd = summary.cwd ?? VMHelper.guestHome
        var config = PaneConfig()
        config.cwd = cwd
        config.resumeID = summary.id
        config.skipPermissions = true
        return openTerminalTab(title: summary.title, config: config) { session in
            session.resume(id: summary.id, cwd: cwd, skipPermissions: true)
        }
    }

    func openFork(_ summary: SessionSummary) {
        let cwd = summary.cwd ?? VMHelper.guestHome
        var config = PaneConfig()
        config.cwd = cwd
        config.resumeID = summary.id
        config.skipPermissions = true
        openTerminalTab(title: summary.title, config: config) { session in
            session.fork(id: summary.id, cwd: cwd, skipPermissions: true)
        }
    }

    func openForkedSession(
        _ summary: SessionSummary,
        originalPrompt: String?,
        title: String? = nil
    ) {
        let cwd = summary.cwd ?? VMHelper.guestHome
        var config = PaneConfig()
        config.cwd = cwd
        config.resumeID = summary.id
        config.skipPermissions = true
        let trimmed = summary.title.count > 18 ? String(summary.title.prefix(18)) + "…" : summary.title
        let displayTitle = title ?? ("分叉 · " + (trimmed.isEmpty ? "会话" : trimmed))
        openTerminalTab(
            title: displayTitle,
            config: config,
            prefill: originalPrompt,
            customTitle: displayTitle
        ) { session in
            session.resume(id: summary.id, cwd: cwd, skipPermissions: true)
        }
    }

    func openResumeAt(_ summary: SessionSummary, messageID: String) {
        let cwd = summary.cwd ?? VMHelper.guestHome
        var config = PaneConfig()
        config.cwd = cwd
        config.resumeID = summary.id
        config.skipPermissions = true
        openTerminalTab(title: summary.title, config: config) { session in
            session.resumeAt(id: summary.id, messageID: messageID, cwd: cwd, skipPermissions: true)
        }
    }

    @discardableResult
    private func openTerminalTab(
        title: String,
        config: PaneConfig,
        prefill: String? = nil,
        customTitle: String? = nil,
        start: (VMTerminalSession) -> Void
    ) -> VMTerminalSession {
        let pane = PaneNode.pane(config)
        let trimmed = title.count > 24 ? String(title.prefix(24)) + "…" : title
        let tab = WorkspaceTab(
            id: UUID(),
            title: trimmed.isEmpty ? "会话" : trimmed,
            root: pane
        )
        tabs.append(tab)
        selectedTabID = tab.id
        focusedPaneID = pane.id
        if let prefill, !prefill.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prefillByPane[pane.id] = prefill
        }
        if let customTitle, !customTitle.isEmpty {
            paneTitles[pane.id] = customTitle
        }
        let session = session(for: pane.id)
        start(session)
        scheduleSave()
        return session
    }

    func saveNow() {
        guard persistenceEnabled else { return }
        saveWorkItem?.cancel()
        WorkspaceStore.save(WorkspaceSnapshot(tabs: tabs, selectedTabID: selectedTabID))
    }

    func applyThemeToSessions() {
        for (_, session) in sessions {
            session.applyTheme()
        }
    }

    func stopAllSessions() {
        for (_, session) in sessions {
            session.stop()
        }
    }

    private func scheduleSave() {
        guard persistenceEnabled else { return }
        saveWorkItem?.cancel()
        let snapshot = WorkspaceSnapshot(tabs: tabs, selectedTabID: selectedTabID)
        let item = DispatchWorkItem { WorkspaceStore.save(snapshot) }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }
}
