import Foundation

enum LauncherConfig {
    private struct Config: Decodable {
        let command: [String]?
        let statusCommand: [String]?
        let restartCommand: [String]?

        enum CodingKeys: String, CodingKey {
            case command
            case statusCommand = "status_command"
            case restartCommand = "restart_command"
        }
    }

    private static func load() -> Config? {
        let path = NSHomeDirectory() + "/.claude-panel-launcher.json"
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(Config.self, from: data)
    }

    static var command: [String] {
        let raw = load()?.command?.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? []
        return raw.isEmpty ? ["claude"] : raw
    }

    static func claude(_ args: [String] = []) -> [String] {
        command + args
    }

    static var statusCommand: [String]? {
        let raw = load()?.statusCommand?.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? []
        return raw.isEmpty ? nil : raw
    }

    static var restartCommand: [String]? {
        let raw = load()?.restartCommand?.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? []
        return raw.isEmpty ? nil : raw
    }
}
