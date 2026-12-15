import Foundation

struct QueryError: LocalizedError {
    let message: String
    var channelDown = false
    var errorDescription: String? { message }
}

final class QueryService {
    static let shared = QueryService()
    static let vmChannelDownMessage = "虚拟机工具通道无响应：电脑睡眠唤醒后 Parallels Tools 可能失效。点「修复连接」会短暂挂起并恢复虚拟机（正在运行的终端会话会中断），或手动重启虚拟机后点「重试」。"
    private static let gate = DispatchQueue(label: "claude-panel.query.gate")
    private let stateLock = NSLock()
    private var channelDownAt: Date?
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    func run(_ operation: String, _ arguments: [String] = [], timeout: TimeInterval = 90) throws -> Data {
        if channelDown() {
            throw QueryError(message: Self.vmChannelDownMessage, channelDown: true)
        }
        let data = try Self.gate.sync {
            try runOnce(operation, arguments, timeout: timeout, allowRetry: true)
        }
        markChannelDown(false)
        return data
    }

    static func serialized<T>(_ work: () throws -> T) rethrows -> T {
        try gate.sync(execute: work)
    }

    func decode<T: Decodable>(_ type: T.Type, operation: String, arguments: [String] = [], timeout: TimeInterval = 90) throws -> T {
        let data = try run(operation, arguments, timeout: timeout)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw QueryError(message: "解析数据失败：\(error.localizedDescription)")
        }
    }

    /// Clears the cooldown so the next call really tries the VM again
    /// (used by the retry button after the user restarts the VM).
    func clearChannelCooldown() {
        markChannelDown(false)
    }

    private func channelDown() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let at = channelDownAt else { return false }
        return Date().timeIntervalSince(at) < 20
    }

    private func markChannelDown(_ down: Bool) {
        stateLock.lock()
        channelDownAt = down ? Date() : nil
        stateLock.unlock()
    }


    private final class TimeoutFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false

        func set() {
            lock.lock()
            fired = true
            lock.unlock()
        }

        var value: Bool {
            lock.lock()
            defer { lock.unlock() }
            return fired
        }
    }

    private func runOnce(_ operation: String, _ arguments: [String], timeout: TimeInterval, allowRetry: Bool) throws -> Data {
        let payload: [String: Any] = ["op": operation, "args": arguments]
        let payloadData = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data()
        let encoded = "b64:" + payloadData.base64EncodedString()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/local/bin/prlctl")
        process.arguments = ["exec", "macOS", "/usr/bin/python3", "-", encoded]

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            throw QueryError(message: "无法启动 prlctl：\(error.localizedDescription)")
        }

        try? stdin.fileHandleForWriting.write(contentsOf: Data(vmQueryPython.utf8))
        try? stdin.fileHandleForWriting.close()

        let timedOut = TimeoutFlag()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                timedOut.set()
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        if timedOut.value && outData.isEmpty {
            markChannelDown(true)
            throw QueryError(message: Self.vmChannelDownMessage, channelDown: true)
        }

        if let errorResponse = try? decoder.decode(QueryErrorResponse.self, from: outData),
           let message = errorResponse.error {
            throw QueryError(message: message)
        }

        let errText = String(data: errData, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 || outData.isEmpty {
            if allowRetry && outData.isEmpty,
               errText.contains("PrlJob") || errText.contains("Invalid argument") {
                Thread.sleep(forTimeInterval: 0.4)
                return try runOnce(operation, arguments, timeout: timeout, allowRetry: false)
            }
            let message = errText.isEmpty
                ? "查询失败（退出码 \(process.terminationStatus)）"
                : errText
            throw QueryError(message: message)
        }
        return outData
    }
}

/// Host-side recovery for the wedged Parallels Tools exec channel.
/// Suspending and resuming the VM rebuilds the channel without a full reboot.
enum VMChannelRepair {
    private static let prlctl = "/usr/local/bin/prlctl"

    static func repair() -> Bool {
        let status = run(["status", "macOS"], timeout: 15)
        if status.contains("running") {
            _ = run(["suspend", "macOS"], timeout: 120)
        }
        let start = run(["start", "macOS"], timeout: 120)
        guard start.contains("successfully started") || start.contains("already running") else {
            return false
        }
        for _ in 0..<15 {
            let probe = run(["exec", "macOS", "/bin/echo", "panel-probe"], timeout: 6)
            if probe.contains("panel-probe") {
                return true
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return false
    }

    private static func run(_ arguments: [String], timeout: TimeInterval) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: prlctl)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return ""
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(200_000)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
