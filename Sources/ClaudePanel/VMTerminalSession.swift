import AppKit
import Foundation
import SwiftTerm

private enum Frame {
    static func make(_ type: UInt8, _ payload: Data) -> Data {
        var data = Data([type])
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    static func data(_ payload: Data) -> Data {
        make(1, payload)
    }

    static func resize(rows: Int, cols: Int) -> Data {
        var payload = Data()
        var r = UInt16(clamping: rows).bigEndian
        var c = UInt16(clamping: cols).bigEndian
        withUnsafeBytes(of: &r) { payload.append(contentsOf: $0) }
        withUnsafeBytes(of: &c) { payload.append(contentsOf: $0) }
        return make(2, payload)
    }

    static func close() -> Data {
        make(3, Data())
    }
}

final class PanelTerminalView: TerminalView {
    var pasteHandler: ((NSPasteboard) -> Bool)?

    override func paste(_ sender: Any) {
        if pasteHandler?(NSPasteboard.general) == true {
            return
        }
        super.paste(sender)
    }
}

struct TerminalScreenStatus {
    var model: String?
    var effort: String?
    var permission: String?
    var contextPercent: Int?
}

final class VMTerminalSession: NSObject, ObservableObject, TerminalViewDelegate {
    let terminalView: TerminalView

    @Published private(set) var cols = 80
    @Published private(set) var rows = 24
    @Published private(set) var status = "未启动"
    @Published private(set) var title = "终端"
    @Published private(set) var running = false
    @Published private(set) var everStarted = false
    @Published private(set) var sessionID: String?
    @Published private(set) var launchStalled = false

    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private let writeQueue = DispatchQueue(label: "claude-panel.vmterm.write")
    private var started = false
    private var stderrText = ""
    private var pendingPrompt: String?
    private var promptTimer: Timer?
    private var startedAt: Date?
    private var launchWatchdog: DispatchWorkItem?
    private var receivedOutput = false
    private var sleepHeld = false


    override init() {
        let view = PanelTerminalView(
            frame: NSRect(x: 0, y: 0, width: 900, height: 500),
            font: nil
        )
        terminalView = view
        super.init()
        view.pasteHandler = { [weak self] pasteboard in
            self?.handleTerminalPaste(pasteboard) ?? false
        }
        terminalView.terminalDelegate = self
        terminalView.font = NSFont(name: "SFMono-Regular", size: 13)
            ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        terminalView.nativeBackgroundColor = Theme.terminalBackground
        terminalView.nativeForegroundColor = Theme.terminalForeground
    }

    func applyTheme() {
        terminalView.nativeBackgroundColor = Theme.terminalBackground
        terminalView.nativeForegroundColor = Theme.terminalForeground
        terminalView.needsDisplay = true
    }

    deinit {
        releaseSleep()
        terminateProcess()
    }

    private func holdSleep() {
        guard !sleepHeld else { return }
        sleepHeld = true
        SleepGuard.shared.sessionStarted()
    }

    private func releaseSleep() {
        guard sleepHeld else { return }
        sleepHeld = false
        SleepGuard.shared.sessionEnded()
    }

    // MARK: - Commands

    func startNew(cwd: String, skipPermissions: Bool) {
        var command = LauncherConfig.claude()
        if skipPermissions { command.append("--dangerously-skip-permissions") }
        let sid = UUID().uuidString.lowercased()
        command += ["--session-id", sid]
        sessionID = sid
        start(command: command, cwd: cwd, brokerKey: sid)
    }

    func continueLast(cwd: String, skipPermissions: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let latest = Self.latestSessionID(cwd: cwd)
            DispatchQueue.main.async {
                guard let self, !self.running else { return }
                var command = LauncherConfig.claude()
                if skipPermissions { command.append("--dangerously-skip-permissions") }
                if let latest {
                    command += ["--resume", latest]
                    self.sessionID = latest
                    self.start(command: command, cwd: cwd, brokerKey: latest)
                } else {
                    command.append("--continue")
                    self.sessionID = nil
                    self.start(command: command, cwd: cwd, brokerKey: "continue:" + cwd)
                }
            }
        }
    }

    private static func latestSessionID(cwd: String) -> String? {
        struct Payload: Decodable {
            struct Item: Decodable {
                let id: String
                let cwd: String?
                let updated: Double
            }
            let sessions: [Item]
        }
        guard let payload = try? QueryService.shared.decode(
            Payload.self, operation: "sessions", arguments: [cwd]
        ) else { return nil }
        let normalized = (cwd as NSString).standardizingPath
        return payload.sessions
            .filter { (($0.cwd ?? cwd) as NSString).standardizingPath == normalized }
            .max { $0.updated < $1.updated }?.id
    }

    func resume(id: String, cwd: String, skipPermissions: Bool) {
        let sid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty else { return }
        var command = LauncherConfig.claude()
        if skipPermissions { command.append("--dangerously-skip-permissions") }
        command += ["--resume", sid]
        sessionID = sid
        start(command: command, cwd: cwd, brokerKey: sid)
    }

    func fork(id: String, cwd: String, skipPermissions: Bool) {
        let sid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty else { return }
        let forkID = UUID().uuidString.lowercased()
        var command = LauncherConfig.claude()
        if skipPermissions { command.append("--dangerously-skip-permissions") }
        command += ["--resume", sid, "--fork-session", "--session-id", forkID]
        sessionID = forkID
        start(command: command, cwd: cwd, brokerKey: forkID)
    }

    func resumeAt(id: String, messageID: String, cwd: String, skipPermissions: Bool) {
        let sid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let mid = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sid.isEmpty, !mid.isEmpty else { return }
        let forkID = UUID().uuidString.lowercased()
        var command = LauncherConfig.claude()
        if skipPermissions { command.append("--dangerously-skip-permissions") }
        command += ["--resume", sid, "--fork-session", "--session-id", forkID, "--resume-session-at", mid]
        sessionID = forkID
        start(command: command, cwd: cwd, brokerKey: forkID)
    }

    func start(command: [String], cwd: String, brokerKey: String? = nil, attachOnly: Bool = false) {
        guard !running else { return }

        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe?.fileHandleForWriting.close()

        let terminal = terminalView.getTerminal()
        let startRows = terminal.rows > 0 ? terminal.rows : 24
        let startCols = terminal.cols > 0 ? terminal.cols : 80
        rows = startRows
        cols = startCols

        let cwdValue = cwd.isEmpty ? Self.home : cwd
        let config = VMHelper.config(command: command, cwd: cwdValue, rows: startRows, cols: startCols, brokerKey: brokerKey, attachOnly: attachOnly)
        let args = VMHelper.prlctlArguments(config)

        let stdinP = Pipe()
        let stdoutP = Pipe()
        let stderrP = Pipe()
        stdinPipe = stdinP
        stdoutPipe = stdoutP
        stderrPipe = stderrP

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/local/bin/prlctl")
        proc.arguments = args
        proc.standardInput = stdinP
        proc.standardOutput = stdoutP
        proc.standardError = stderrP

        stdoutP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self = self, !data.isEmpty else { return }
            // SwiftTerm touches AppKit views (cursor handling) while feeding, so
            // the bytes must be parsed on the main thread.
            DispatchQueue.main.async {
                self.receivedOutput = true
                if self.launchStalled {
                    self.launchStalled = false
                    self.status = "运行中"
                }
                self.launchWatchdog?.cancel()
                self.terminalView.feed(byteArray: ArraySlice(data))
            }
        }

        stderrP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self = self, !data.isEmpty else { return }
            if let text = String(data: data, encoding: .utf8) {
                self.stderrText += text
            }
        }

        proc.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.launchWatchdog?.cancel()
                self.launchStalled = false
                self.releaseSleep()
                self.running = false
                self.started = false
                stdoutP.fileHandleForReading.readabilityHandler = nil
                stderrP.fileHandleForReading.readabilityHandler = nil
                let suffix = self.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                self.status = finished.terminationStatus == 0 ? "已结束" : "退出码 \(finished.terminationStatus)"
                if !suffix.isEmpty {
                    self.status += " · " + String(suffix.suffix(300))
                }
                var endMessage = "\r\n[会话已结束"
                if finished.terminationStatus != 0 {
                    endMessage += "，退出码 \(finished.terminationStatus)"
                }
                endMessage += "]"
                if !suffix.isEmpty {
                    endMessage += "\r\n" + String(suffix.suffix(800))
                }
                let elapsed = self.startedAt.map { Date().timeIntervalSince($0) } ?? 99
                let screen = self.screenSnapshot(maxLines: 24).lowercased()
                if screen.contains("not logged in") || screen.contains("please run /login")
                    || suffix.lowercased().contains("not logged in") {
                    endMessage += "\r\n[提示] VM 内 Claude 未登录：请在虚拟机中启动 Claude Code 并执行 /login。\r\n"
                } else if finished.terminationStatus != 0 && elapsed < 8 {
                    endMessage += "\r\n[提示] 会话启动后很快退出，请检查 VM 内 Claude CLI 与登录状态。\r\n"
                }
                endMessage += "\r\n"
                self.terminalView.feed(text: endMessage)
            }
        }

        do {
            try QueryService.serialized { try proc.run() }
        } catch {
            status = "启动失败：\(error.localizedDescription)"
            return
        }

        terminalView.feed(text: "\u{1b}c")
        process = proc
        started = true
        running = true
        everStarted = true
        holdSleep()
        startedAt = Date()
        status = "运行中"
        stderrText = ""
        receivedOutput = false
        launchStalled = false
        launchWatchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.running, !self.receivedOutput else { return }
            self.launchStalled = true
            self.status = "虚拟机无响应"
        }
        launchWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: watchdog)
        NotificationCenter.default.post(name: .workspaceSessionStarted, object: self)
        writeFrame(Frame.resize(rows: startRows, cols: startCols))
        DispatchQueue.main.async {
            self.terminalView.window?.makeFirstResponder(self.terminalView)
            self.deliverPendingPromptIfReady()
        }
    }

    func stop() {
        guard running else { return }
        clearPendingPrompt()
        writeFrame(Frame.close())
        try? stdinPipe?.fileHandleForWriting.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, let proc = self.process, proc.isRunning else { return }
            proc.terminate()
        }
    }

    func sendText(_ text: String) {
        guard running else { return }
        writeFrame(Frame.data(Data(text.utf8)))
    }

    func sendPaste(_ text: String) {
        guard running else { return }
        let wrapped = "\u{1B}[200~" + text + "\u{1B}[201~"
        writeFrame(Frame.data(Data(wrapped.utf8)))
    }

    private func handleTerminalPaste(_ pasteboard: NSPasteboard) -> Bool {
        guard running else { return false }

        let urls = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if !urls.isEmpty {
            let attachments = urls.compactMap(AttachmentStore.prepareFileURL)
            guard !attachments.isEmpty else { return false }
            sendPasteText(attachments.map(\.vmPath).joined(separator: "\n"))
            return true
        }

        if NSImage(pasteboard: pasteboard) != nil {
            // Claude reads images from the VM clipboard when it receives Ctrl+V.
            sendText("\u{16}")
            return true
        }

        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            return false
        }
        sendPasteText(text)
        return true
    }

    private func sendPasteText(_ text: String) {
        if terminalView.terminal.bracketedPasteMode {
            sendPaste(text)
        } else {
            sendText(text)
        }
    }

    /// Queues a prompt until the Claude TUI is idle and accepting input, then
    /// pastes it and presses Return. Used by the management composer, where the
    /// session may still be starting or resuming.
    func sendPrompt(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingPrompt = trimmed
        deliverPendingPromptIfReady()
    }

    private func deliverPendingPromptIfReady() {
        guard pendingPrompt != nil else { return }
        let elapsed = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        guard running, elapsed > 1.5, screenIsInputReady() else {
            schedulePromptRetry()
            return
        }
        guard let prompt = pendingPrompt else { return }
        pendingPrompt = nil
        promptTimer?.invalidate()
        promptTimer = nil
        sendPaste(prompt)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.sendText("\r")
        }
    }

    private func schedulePromptRetry() {
        guard pendingPrompt != nil, promptTimer == nil else { return }
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.deliverPendingPromptIfReady()
        }
        RunLoop.main.add(timer, forMode: .common)
        promptTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self = self, self.pendingPrompt != nil else { return }
            self.pendingPrompt = nil
            self.promptTimer?.invalidate()
            self.promptTimer = nil
        }
    }

    private func clearPendingPrompt() {
        pendingPrompt = nil
        promptTimer?.invalidate()
        promptTimer = nil
    }

    func screenStatus() -> TerminalScreenStatus {
        guard let terminal = terminalView.terminal, terminal.rows > 0 else {
            return TerminalScreenStatus()
        }
        var rows: [String] = []
        for row in 0..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            var text = ""
            for col in 0..<terminal.cols {
                text.append(line[col].getCharacter())
            }
            rows.append(
                text
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .replacingOccurrences(of: "\u{200B}", with: "")
                    .trimmingCharacters(in: .whitespaces)
            )
        }

        let bottom = rows.suffix(8).joined(separator: " ")
        let top = rows.prefix(8).joined(separator: " ")
        let lowerBottom = bottom.lowercased()
        var status = TerminalScreenStatus()

        if lowerBottom.contains("bypass permissions") {
            status.permission = "Bypass"
        } else if lowerBottom.contains("accept edits") {
            status.permission = "Accept edits"
        } else if lowerBottom.contains("plan mode") {
            status.permission = "Plan"
        } else if lowerBottom.contains("manual")
                    || lowerBottom.contains("ask before")
                    || lowerBottom.contains("default permissions") {
            status.permission = "Manual"
        }

        let modelSource = top + " " + bottom
        if let range = modelSource.range(
            of: "(?i)(opus|sonnet|haiku)(\\s+\\d+(\\.\\d+)?)?",
            options: .regularExpression
        ) {
            status.model = String(modelSource[range])
        } else if let range = modelSource.range(
            of: "(?i)deepseek[-\\w.]*",
            options: .regularExpression
        ) {
            status.model = String(modelSource[range])
        }

        if let range = lowerBottom.range(
            of: "\\b(max|high|medium|low)\\b",
            options: .regularExpression
        ) {
            status.effort = String(bottom[range]).capitalized
        }

        if let range = bottom.range(
            of: "(\\d+)\\s*%\\s*(context|上下文)",
            options: [.regularExpression, .caseInsensitive]
        ) {
            let digits = bottom[range].filter(\.isNumber)
            status.contextPercent = Int(digits)
        }

        return status
    }

    /// Cycles Claude's Shift+Tab permission modes until the footer shows the
    /// requested mode. Used by the management permission menu.
    func cyclePermissionMode(to target: String) {
        guard running else { return }
        var attempts = 0

        func step() {
            let current = screenStatus().permission ?? "Manual"
            if current == target || attempts >= 4 {
                return
            }
            sendText("\u{1B}[Z")
            attempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                step()
            }
        }
        step()
    }

    func screenIsInputReady() -> Bool {
        guard let terminal = terminalView.terminal, terminal.rows > 0 else { return false }
        if screenIsGenerating() { return false }
        let start = max(0, terminal.rows - 12)
        for row in start..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            var text = ""
            for col in 0..<terminal.cols {
                text.append(line[col].getCharacter())
            }
            if text.contains("❯")
                || text.contains("bypass permissions")
                || text.contains("shift+tab to cycle") {
                return true
            }
        }
        return false
    }

    func screenSnapshot(maxLines: Int = 18) -> String {
        guard let terminal = terminalView.terminal else { return "" }
        var rows: [String] = []
        for row in 0..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            var text = ""
            for col in 0..<terminal.cols {
                let character = line[col].getCharacter()
                text.append(character == "\u{0}" ? " " : character)
            }
            rows.append(
                text
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .replacingOccurrences(of: "\u{200B}", with: "")
                    .trimmingCharacters(in: .whitespaces)
            )
        }

        var end = rows.count
        if let index = rows.lastIndex(where: {
            $0.contains("❯") || $0.contains("bypass permissions")
        }) {
            end = index
        }

        let content = rows[..<end].filter { line in
            guard !line.isEmpty else { return false }
            let isSeparator = line.allSatisfy {
                $0 == "─" || $0 == "━" || $0 == "-" || $0 == " " || $0 == "╌"
            }
            return !isSeparator
        }
        return content.suffix(maxLines).joined(separator: "\n")
    }

    /// Full-screen TUIs only repaint when the terminal size changes. After the
    /// workspace view is re-attached, nudge the size by one row so Claude
    /// redraws its alternate screen instead of leaving it blank.
    func forceRepaint() {
        guard running, started, !screenIsGenerating() else { return }
        let r = max(rows, 4)
        let c = max(cols, 20)
        writeFrame(Frame.resize(rows: r - 1, cols: c))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self, self.running else { return }
            self.writeFrame(Frame.resize(rows: r, cols: c))
        }
    }

    func screenIsGenerating() -> Bool {
        guard let terminal = terminalView.terminal else { return false }
        let start = max(0, terminal.rows - 8)
        for row in start..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            var text = ""
            for col in 0..<terminal.cols {
                text.append(line[col].getCharacter())
            }
            let lower = text.lowercased()
            if lower.contains("esc to interrupt")
                || lower.contains("esc to cancel")
                || lower.contains("esc 中断") {
                return true
            }
        }
        return false
    }

    private func terminateProcess() {
        clearPendingPrompt()
        try? stdinPipe?.fileHandleForWriting.close()
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
    }

    private func writeFrame(_ data: Data) {
        writeQueue.async { [weak self] in
            guard let self = self, let pipe = self.stdinPipe else { return }
            do {
                try pipe.fileHandleForWriting.write(contentsOf: data)
            } catch {
                // Session already ended.
            }
        }
    }

    // MARK: - TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard newCols >= 2, newRows >= 2 else { return }
        DispatchQueue.main.async {
            self.cols = newCols
            self.rows = newRows
        }
        if started && running {
            writeFrame(Frame.resize(rows: newRows, cols: newCols))
        }
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        DispatchQueue.main.async { self.title = title }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard running else { return }
        writeFrame(Frame.data(Data(data)))
    }

    func scrolled(source: TerminalView, position: Double) {}

    func clipboardCopy(source: TerminalView, content: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(content, forType: .string)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    // MARK: - Constants

    static let home = VMHelper.guestHome
}

/// Keeps the host machine from idling its display while CLI sessions run,
/// because host display sleep/wake can wedge the Parallels Tools exec channel.
final class SleepGuard {
    static let shared = SleepGuard()
    static let settingKey = "keepAwakeWhileSessionsRun"

    private var activeSessions = 0
    private var assertion: NSObjectProtocol?

    private init() {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    func sessionStarted() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeSessions += 1
            self.refresh()
        }
    }

    func sessionEnded() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeSessions = max(0, self.activeSessions - 1)
            self.refresh()
        }
    }

    private func refresh() {
        let wanted = activeSessions > 0 && UserDefaults.standard.bool(forKey: Self.settingKey)
        if wanted, assertion == nil {
            assertion = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled],
                reason: "Claude 面板正在运行 CLI 会话"
            )
        } else if !wanted, let current = assertion {
            ProcessInfo.processInfo.endActivity(current)
            assertion = nil
        }
    }
}
