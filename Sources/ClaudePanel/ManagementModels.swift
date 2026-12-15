import Foundation

struct QueryErrorResponse: Decodable {
    let error: String?
}

struct ProjectsResponse: Decodable {
    let projects: [ProjectInfo]
    let active: [ActiveSessionInfo]
}

struct ProjectInfo: Decodable, Identifiable {
    var id: String { path }
    let path: String
    let name: String
    let sessionCount: Int
    let lastActivity: Double
    let hostPath: String?
}

struct ActiveSessionInfo: Decodable {
    let sessionId: String
    let pid: Int?
    let cwd: String?
    let status: String?
    let name: String?
    let entrypoint: String?
}

struct SessionsResponse: Decodable {
    let sessions: [SessionSummary]
}

struct SessionSummary: Codable, Identifiable, Hashable {
    let id: String
    let file: String
    let cwd: String?
    let title: String
    let firstPrompt: String?
    let lastPrompt: String?
    let updated: Double
    let size: Int
    let userMessages: Int
    let assistantMessages: Int
    let toolCalls: Int
    let messages: Int
    let model: String
    let branch: String
    let entrypoint: String
    var active: Bool?
    var activeStatus: String?
    var activeName: String?
    var hostPath: String?
    let compactCount: Int?
    var forkParentID: String?
    var forkParentTitle: String?
    var forkPrompt: String?
    var forkCreatedAt: Double?
}

struct SessionIndexEntry: Decodable {
    let file: String
    let id: String
    let mtime: Double
    let size: Int
}

struct SessionIndexResponse: Decodable {
    let files: [SessionIndexEntry]
    let active: [ActiveSessionInfo]
}

struct SessionSummariesResponse: Decodable {
    let sessions: [SessionSummary]
}

struct ArtifactFile: Decodable, Identifiable, Hashable {
    let path: String
    let name: String
    let kind: String
    let size: Int
    let mtime: Double
    let hostPath: String?

    var id: String { path }
    var isImage: Bool { kind == "image" }
    var isText: Bool { kind == "text" }
}

struct ArtifactsResponse: Decodable {
    let root: String
    let since: Double?
    let files: [ArtifactFile]
    let truncated: Bool?
}

struct ArtifactContentResponse: Decodable {
    let path: String
    let kind: String
    let size: Int
    let base64: String?
    let text: String?
    let truncated: Bool?
}

struct SessionUsage: Decodable {
    let model: String
    let inputTokens: Int
    let cacheCreationInputTokens: Int
    let cacheReadInputTokens: Int
    let outputTokens: Int
    let contextTokens: Int
    let timestamp: String?
}

struct CachedSession: Codable {
    var mtime: Double
    var size: Int
    var summary: SessionSummary
}

struct SessionTreeItem: Identifiable {
    let session: SessionSummary
    let depth: Int
    let childCount: Int

    var id: String { session.id }
}

struct ForkInfo: Codable {
    var parentID: String
    var parentTitle: String
    var prompt: String
    var createdAt: Double
}

final class ForkStore {
    static let shared = ForkStore()

    private(set) var items: [String: ForkInfo] = [:]

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
            .appendingPathComponent("forks.json")
    }

    private init() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: ForkInfo].self, from: data) else {
            return
        }
        items = decoded
    }

    func info(for sessionID: String) -> ForkInfo? {
        items[sessionID]
    }

    func record(forkID: String, parentID: String, parentTitle: String, prompt: String) {
        items[forkID] = ForkInfo(
            parentID: parentID,
            parentTitle: parentTitle,
            prompt: prompt,
            createdAt: Date().timeIntervalSince1970
        )
        save()
    }

    func remove(forkID: String) {
        items.removeValue(forKey: forkID)
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

struct ForkSessionResponse: Decodable {
    let session: SessionSummary
    let sessionId: String
    let file: String
    let cwd: String?
    let keptLines: Int
    let sourceFile: String
}

struct TimelineResponse: Decodable {
    let id: String
    let file: String
    let cwd: String?
    let title: String
    let updated: Double
    let size: Int
    let userMessages: Int
    let assistantMessages: Int
    let toolCalls: Int
    let messages: Int
    let model: String
    let branch: String
    let entrypoint: String
    let active: Bool?
    let activeStatus: String?
    let hostPath: String?
    let compactCount: Int?
    let nodes: [TimelineNode]
    let truncated: Bool?
}

struct SessionTailResponse: Decodable {
    let nodes: [TimelineNode]
    let offset: Int
    let size: Int
    let mtime: Double
    let reset: Bool?
    let active: Bool?
    let activeStatus: String?
    let activeName: String?
    let summary: SessionSummary?
    let hostPath: String?
}

struct TimelineNode: Decodable, Identifiable, Hashable {
    let id: String
    let uuid: String?
    let parentUuid: String?
    let kind: String
    let role: String
    let timestamp: String?
    let text: String
    let toolName: String
    let toolSummary: String
}

struct Capabilities: Decodable {
    let version: String
    let flags: CapabilityFlags
    let sdkAvailable: Bool
    let launcherStatus: String
    let helpExcerpt: String?
}

struct CapabilityFlags: Decodable {
    let canContinue: Bool
    let canResume: Bool
    let canForkSession: Bool
    let canSessionId: Bool
    let canResumeSessionAt: Bool

    enum CodingKeys: String, CodingKey {
        case canContinue = "continue"
        case canResume = "resume"
        case canForkSession = "forkSession"
        case canSessionId = "sessionId"
        case canResumeSessionAt = "resumeSessionAt"
    }
}

struct DeleteResponse: Decodable {
    let movedTo: String
}

struct GitStatusResponse: Decodable {
    let path: String
    let status: String
    let stderr: String
    let code: Int
}

struct PathExistsResponse: Decodable {
    let path: String
    let exists: Bool
}

struct SearchResponse: Decodable {
    let matches: [SearchMatch]
}

struct SearchMatch: Decodable, Identifiable {
    var id: String { sessionId }
    let sessionId: String
    let file: String
    let title: String
    let cwd: String?
    let updated: Double
    let snippet: String
    let hostPath: String?
}

struct WorktreeResponse: Decodable {
    let path: String
    let branch: String
    let output: String
}

struct DetachedSession: Codable, Hashable, Identifiable {
    var id: String { "\(mode)|\(resumeID)|\(cwd)|\(title)" }
    var cwd: String
    var resumeID: String
    var skipPermissions: Bool
    var title: String
    var mode: String
}

final class AliasStore: ObservableObject {
    static let shared = AliasStore()
    @Published private(set) var items: [String: String] = [:]

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
            .appendingPathComponent("aliases.json")
    }

    private init() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        items = decoded
    }

    func alias(for sessionID: String) -> String? {
        guard let value = items[sessionID] else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func setAlias(_ alias: String, for sessionID: String) {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            items.removeValue(forKey: sessionID)
        } else {
            items[sessionID] = trimmed
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

final class SessionOrderStore {
    static let shared = SessionOrderStore()

    private(set) var orders: [String: [String]] = [:]

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
            .appendingPathComponent("session-order.json")
    }

    private init() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return
        }
        orders = decoded
    }

    func ids(for key: String) -> [String] {
        orders[key] ?? []
    }

    func set(_ ids: [String], for key: String) {
        orders[key] = ids
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(orders) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

struct ProjectRow: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let sessionCount: Int
    let lastActivity: Double
    let hostPath: String?
    let favorite: Bool
    let manual: Bool
}

struct ProjectMeta: Codable {
    var path: String
    var favorite: Bool = false
    var tags: [String] = []
    var note: String = ""
    var manual: Bool = false
}

final class ProjectMetaStore: ObservableObject {
    static let shared = ProjectMetaStore()

    @Published private(set) var items: [String: ProjectMeta] = [:]

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("ClaudePanel", isDirectory: true)
            .appendingPathComponent("projects.json")
    }

    private init() {
        load()
    }

    func meta(for path: String) -> ProjectMeta {
        items[path] ?? ProjectMeta(path: path)
    }

    func favorite(for path: String) -> Bool {
        meta(for: path).favorite
    }

    func setFavorite(_ path: String, _ value: Bool) {
        var item = meta(for: path)
        item.favorite = value
        items[path] = item
        save()
    }

    func addManual(_ path: String) {
        var item = meta(for: path)
        item.manual = true
        items[path] = item
        save()
    }

    func remove(_ path: String) {
        items.removeValue(forKey: path)
        save()
    }

    func setNote(_ note: String, for path: String) {
        var item = meta(for: path)
        item.note = note
        items[path] = item
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: ProjectMeta].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
