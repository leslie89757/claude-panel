import Foundation
import Darwin

enum VMHelper {
    static let bootstrap = "exec(__import__(\"base64\").b64decode(__import__(\"sys\").argv[1]))"

    static func base64(_ data: Data) -> String {
        data.base64EncodedString()
    }

    static func base64(_ string: String) -> String {
        base64(Data(string.utf8))
    }

    private static var environment: [String: String] {
        ProcessInfo.processInfo.environment
    }

    private static var vmUID: Int {
        if let raw = environment["CLAUDE_PANEL_VM_UID"], let value = Int(raw) {
            return value
        }
        return 501
    }

    private static var vmUser: String {
        if let value = environment["CLAUDE_PANEL_VM_USER"], !value.isEmpty {
            return value
        }
        if let entry = getpwuid(uid_t(vmUID)), let name = entry.pointee.pw_name {
            return String(cString: name)
        }
        return NSUserName()
    }

    static var guestHome: String {
        environment["CLAUDE_PANEL_GUEST_HOME"] ?? NSHomeDirectory()
    }

    static func config(
        command: [String],
        cwd: String,
        rows: Int,
        cols: Int,
        brokerKey: String? = nil,
        attachOnly: Bool = false
    ) -> [String: Any] {
        let env: [String: String] = [
            "HOME": guestHome,
            "USER": vmUser,
            "LOGNAME": vmUser,
            "SHELL": "/bin/zsh",
            "PATH": guestHome + "/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "TERM": "xterm-256color",
            "COLORTERM": "truecolor",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "DISABLE_AUTOUPDATER": "1"
        ]
        var payload: [String: Any] = [
            "cmd": command,
            "cwd": cwd,
            "rows": rows,
            "cols": cols,
            "env": env
        ]
        if let brokerKey, !brokerKey.isEmpty {
            payload["broker_key"] = brokerKey
            payload["attach_only"] = attachOnly
        }
        return payload
    }

    static func prlctlArguments(_ config: [String: Any]) -> [String] {
        let configData = (try? JSONSerialization.data(withJSONObject: config, options: [])) ?? Data("{}".utf8)
        let payload = "/usr/bin/python3 -c '\(bootstrap)' \(base64(vmHelperPython)) \(base64(configData))"
        let guestArg = "\"\(payload.replacingOccurrences(of: "\"", with: "\\\""))\""
        return [
            "exec", "macOS",
            "/bin/launchctl", "asuser", String(vmUID),
            "/usr/bin/su", vmUser, "-c", guestArg
        ]
    }
}
