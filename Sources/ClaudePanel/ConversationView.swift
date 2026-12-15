import AppKit
import SwiftUI

enum ConversationItem: Identifiable {
    case user(TimelineNode)
    case assistant(TimelineNode)
    case tools([TimelineNode])
    case compact(TimelineNode)
    case notice(TimelineNode)

    var id: String {
        switch self {
        case .user(let node): return "u-" + node.id
        case .assistant(let node): return "a-" + node.id
        case .tools(let nodes): return "t-" + (nodes.first?.id ?? "none") + "-\(nodes.count)"
        case .compact(let node): return "c-" + node.id
        case .notice(let node): return "n-" + node.id
        }
    }
}

func isSystemInjectedUser(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.hasPrefix("<task-notification")
        || trimmed.hasPrefix("<system-reminder")
        || trimmed.hasPrefix("<local-command")
        || trimmed.hasPrefix("<command-name")
        || trimmed.hasPrefix("<user-prompt-submit-hook")
}

func conversationItems(_ nodes: [TimelineNode]) -> [ConversationItem] {
    var items: [ConversationItem] = []
    var toolBuffer: [TimelineNode] = []

    func flushTools() {
        if !toolBuffer.isEmpty {
            items.append(.tools(toolBuffer))
            toolBuffer.removeAll()
        }
    }

    for node in nodes {
        if node.kind == "tool" {
            toolBuffer.append(node)
            continue
        }
        flushTools()
        switch node.kind {
        case "user":
            if isSystemInjectedUser(node.text) {
                items.append(.notice(node))
            } else {
                items.append(.user(node))
            }
        case "assistant":
            items.append(.assistant(node))
        case "compact":
            items.append(.compact(node))
        default:
            break
        }
    }
    flushTools()
    return items
}

private struct ConversationScrollFollowObserver: ViewModifier {
    let onDistance: (CGFloat) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(
                    0,
                    geometry.contentSize.height
                        - geometry.contentOffset.y
                        - geometry.containerSize.height
                )
            } action: { _, distance in
                onDistance(distance)
            }
        } else {
            content
        }
    }
}

struct ConversationView: View {
    let nodes: [TimelineNode]
    let selectedNodeID: String?
    let live: Bool
    let truncated: Bool
    let streamingText: String
    let onSelectUser: (TimelineNode) -> Void

    @State private var follow = true
    @State private var manualPause = false
    @AppStorage("conversationMaxWidth") private var maxContentWidth = 1200.0
    @AppStorage("conversationDensity") private var density = "comfortable"
    @AppStorage("showToolCalls") private var showToolCalls = true

    private var comfortable: Bool { density != "compact" }
    private var contentWidth: CGFloat {
        maxContentWidth > 0 ? CGFloat(maxContentWidth) : .infinity
    }

    private var items: [ConversationItem] {
        let all = conversationItems(nodes)
        guard !showToolCalls else { return all }
        return all.filter { item in
            if case .tools = item { return false }
            return true
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if live {
                        Circle()
                            .fill(follow ? Theme.green : Theme.orange)
                            .frame(width: 6, height: 6)
                        Text(follow ? "实时跟随" : "实时已暂停")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "clock")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                        Text("历史记录")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    if truncated {
                        Text("· 仅显示最近 2000 个节点")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button(follow ? "暂停跟随" : "跟随最新") {
                        if follow {
                            manualPause = true
                            follow = false
                        } else {
                            manualPause = false
                            follow = true
                            scrollToBottom(proxy, animated: true)
                        }
                    }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 10))
                    if !follow {
                        Button("回到底部") {
                            manualPause = false
                            follow = true
                            scrollToBottom(proxy, animated: true)
                        }
                        .buttonStyle(LinkButtonStyle())
                        .font(.system(size: 10))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Theme.contentBackground)

                Rectangle().fill(Theme.separator).frame(height: 1)

                if items.isEmpty {
                    VStack(spacing: 8) {
                        if live {
                            ProgressView().controlSize(.small)
                            Text("等待 CLI 输出…")
                        } else {
                            Text("没有可显示的对话")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: comfortable ? 18 : 10) {
                            ForEach(items) { item in
                                switch item {
                                case .user(let node):
                                    userRow(node)
                                case .assistant(let node):
                                    assistantRow(node)
                                case .tools(let tools):
                                    ToolRunView(tools: tools)
                                case .compact(let node):
                                    compactRow(node)
                                case .notice(let node):
                                    SystemNoticeView(node: node)
                                }
                            }
                            if !streamingText.isEmpty {
                                StreamingPreviewView(text: streamingText)
                            }
                        }
                        .padding(.horizontal, comfortable ? 24 : 16)
                        .padding(.vertical, comfortable ? 18 : 12)
                        .frame(maxWidth: contentWidth, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)

                        Color.clear
                            .frame(height: 1)
                            .id("transcript-bottom")
                    }
                    .modifier(
                        ConversationScrollFollowObserver(onDistance: handleScrollDistance)
                    )
                    .onChange(of: nodes.count) { _, _ in
                        if follow {
                            scrollToBottom(proxy, animated: true)
                        }
                    }
                    .onChange(of: streamingText) { _, _ in
                        if follow {
                            scrollToBottom(proxy, animated: false)
                        }
                    }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            scrollToBottom(proxy, animated: false)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !follow {
                            Button {
                                follow = true
                                scrollToBottom(proxy, animated: true)
                            } label: {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(Circle().fill(.regularMaterial))
                                    .overlay(Circle().stroke(Theme.separator, lineWidth: 1))
                                    .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                            }
                            .buttonStyle(.plain)
                            .padding(18)
                            .help("回到最新")
                        }
                    }
                }
            }
        }
    }

    private func userRow(_ node: TimelineNode) -> some View {
        let selected = selectedNodeID == node.id
        return HStack(alignment: .top, spacing: 8) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Button {
                        onSelectUser(node)
                    } label: {
                        Image(systemName: "scissors")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("从这条提问分叉")

                    Text("你")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(time(node))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 9))
                        .foregroundStyle(selected ? Theme.accent : Color.secondary.opacity(0.5))
                }
                MarkdownText(text: node.text, compact: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Theme.accent.opacity(selected ? 0.16 : 0.09),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.accent.opacity(selected ? 0.38 : 0.16), lineWidth: 1)
                    )
                    .shadow(color: Theme.cardShadow, radius: 6, y: 2)
                    .frame(maxWidth: 560, alignment: .trailing)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelectUser(node) }
        .contextMenu {
            Button("从这条提问分叉") { onSelectUser(node) }
        }
    }

    private func assistantRow(_ node: TimelineNode) -> some View {
        AssistantMessageCard(node: node)
    }

    private func compactRow(_ node: TimelineNode) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(Theme.orange.opacity(0.35)).frame(height: 1)
            Text("会话已压缩")
                .font(.system(size: 9))
                .foregroundStyle(Theme.orange)
            Rectangle().fill(Theme.orange.opacity(0.35)).frame(height: 1)
        }
        .padding(.vertical, 2)
    }

    private func time(_ node: TimelineNode) -> String {
        guard let timestamp = node.timestamp, timestamp.count >= 19 else { return "" }
        let start = timestamp.index(timestamp.startIndex, offsetBy: 11)
        let end = timestamp.index(start, offsetBy: 8)
        return String(timestamp[start..<end])
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("transcript-bottom", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("transcript-bottom", anchor: .bottom)
        }
    }

    private func handleScrollDistance(_ distance: CGFloat) {
        if distance > 30 {
            if follow {
                follow = false
            }
        } else if distance < 8, !manualPause, !follow {
            follow = true
        }
    }
}

private struct AssistantMessageCard: View {
    let node: TimelineNode
    @State private var expanded = false

    private var isLong: Bool {
        node.text.count > 900 || node.text.split(separator: "\n").count > 22
    }

    // A collapsed long reply only shows ~430pt; laying out the whole text makes
    // scrolling through history expensive, so slice to a screenful-plus.
    private var displayedText: String {
        guard isLong, !expanded, node.text.count > 5000 else { return node.text }
        return String(node.text.prefix(5000))
    }

    private var timeLabel: String {
        guard let timestamp = node.timestamp, timestamp.count >= 19 else { return "" }
        let start = timestamp.index(timestamp.startIndex, offsetBy: 11)
        let end = timestamp.index(start, offsetBy: 8)
        return String(timestamp[start..<end])
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.11))
                Text("✳")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 22, height: 22)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("Claude")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(timeLabel)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                    if isLong {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                expanded.toggle()
                            }
                        } label: {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help(expanded ? "收起这条回复" : "展开全部")
                    }
                    Button {
                        copyText()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("复制这条回复")
                }

                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var content: some View {
        MarkdownText(text: displayedText)
            .textSelection(.enabled)
            .frame(maxHeight: isLong && !expanded ? 430 : nil, alignment: .top)
            .clipped()
            .overlay(alignment: .bottom) {
                if isLong && !expanded {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Theme.contentBackground.opacity(0), Theme.contentBackground],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 62)
                        .allowsHitTesting(false)

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                expanded = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("展开全部")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 8)
                    }
                }
            }

        if isLong && expanded {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expanded = false
                }
            } label: {
                Text("收起")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    private func copyText() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(node.text, forType: .string)
    }
}

struct StreamingPreviewView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.green)
                    .frame(width: 5, height: 5)
                Text("逐 token 实时输出")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("面板终端画面")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
            }
            Text(text)
                .font(.system(size: 9.5, design: .monospaced))
                .lineLimit(14)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .padding(.leading, 28)
    }
}

struct SystemNoticeView: View {
    let node: TimelineNode
    @State private var expanded = false

    private var label: String {
        let text = node.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<task-notification") { return "后台任务通知" }
        if text.hasPrefix("<system-reminder") { return "系统提醒" }
        if text.hasPrefix("<local-command") { return "本地命令输出" }
        if text.hasPrefix("<command-name") { return "命令" }
        if text.hasPrefix("<user-prompt-submit-hook") { return "Hook 输出" }
        return "系统消息"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(node.text)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 7)
                    .lineLimit(20)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .padding(.leading, 28)
    }
}

struct ToolRunView: View {
    let tools: [TimelineNode]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if tools.count > 1 {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text("工具调用 ×\(tools.count)")
                            .font(.system(size: 10, weight: .medium))
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.separator).frame(height: 1)
                }
            }

            let visible = (expanded || tools.count <= 3) ? tools : Array(tools.prefix(2))
            VStack(spacing: 0) {
                ForEach(visible) { tool in
                    toolRow(tool)
                }
            }

            if tools.count > 3 && !expanded {
                Button {
                    expanded = true
                } label: {
                    Text("还有 \(tools.count - 2) 个工具调用")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .padding(.leading, 28)
    }

    private func toolRow(_ tool: TimelineNode) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: toolIcon(tool.toolName))
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .frame(width: 12)
            Text(tool.toolName.isEmpty ? "工具" : tool.toolName)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
                .lineLimit(1)
            Text(tool.toolSummary)
                .font(.system(size: 9.5, design: .monospaced))
                .lineLimit(expanded ? 8 : 2)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func toolIcon(_ name: String) -> String {
        switch name {
        case "Bash": return "terminal"
        case "Read": return "doc.text"
        case "Write", "Edit", "MultiEdit": return "square.and.pencil"
        case "Grep", "Glob": return "magnifyingglass"
        case "Task", "Agent": return "person.2"
        case "WebFetch", "WebSearch": return "globe"
        default: return "wrench.and.screwdriver"
        }
    }
}

enum MarkdownBlock {
    case paragraph(String)
    case heading(Int, String)
    case bullet([String])
    case numbered([String])
    case code(String, String?)
    case quote([String])
    case table([[String]])
    case rule
}

enum MarkdownParser {
    private final class BlocksBox {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private final class TextBox {
        let text: Text
        init(_ text: Text) { self.text = text }
    }

    private static let blockCache: NSCache<NSString, BlocksBox> = {
        let cache = NSCache<NSString, BlocksBox>()
        cache.countLimit = 600
        cache.totalCostLimit = 16_000_000
        return cache
    }()

    private static let inlineCache: NSCache<NSString, TextBox> = {
        let cache = NSCache<NSString, TextBox>()
        cache.countLimit = 2000
        cache.totalCostLimit = 16_000_000
        return cache
    }()

    static func parse(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let cached = blockCache.object(forKey: key) {
            return cached.blocks
        }
        let blocks = parseUncached(text)
        blockCache.setObject(BlocksBox(blocks), forKey: key, cost: text.utf8.count)
        return blocks
    }

    static func inline(_ text: String) -> Text {
        let key = text as NSString
        if let cached = inlineCache.object(forKey: key) {
            return cached.text
        }
        let rendered: Text
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            rendered = Text(attributed)
        } else {
            rendered = Text(text)
        }
        inlineCache.setObject(TextBox(rendered), forKey: key, cost: text.utf8.count)
        return rendered
    }

    private static func parseUncached(_ text: String) -> [MarkdownBlock] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                let language = String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                blocks.append(.code(code.joined(separator: "\n"),
                                    language.isEmpty ? nil : language))
                continue
            }

            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let content = trimmed
                    .drop(while: { $0 == "#" })
                    .trimmingCharacters(in: .whitespaces)
                if !content.isEmpty {
                    blocks.append(.heading(min(max(level, 1), 4), content))
                    index += 1
                    continue
                }
            }

            if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") {
                var rows: [[String]] = []
                var cursor = index
                while cursor < lines.count {
                    let row = lines[cursor].trimmingCharacters(in: .whitespaces)
                    if !(row.hasPrefix("|") && row.hasSuffix("|")) { break }
                    let cells = row
                        .dropFirst()
                        .dropLast()
                        .split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    let separator = cells.allSatisfy {
                        !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
                    }
                    if !separator { rows.append(cells) }
                    cursor += 1
                }
                if !rows.isEmpty {
                    blocks.append(.table(rows))
                    index = cursor
                    continue
                }
            }

            if trimmed == "---" || trimmed == "***" {
                blocks.append(.rule)
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                var quotes: [String] = []
                while index < lines.count {
                    let quote = lines[index].trimmingCharacters(in: .whitespaces)
                    if !quote.hasPrefix(">") { break }
                    quotes.append(String(quote.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(quotes))
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    if item.hasPrefix("- ") || item.hasPrefix("* ") || item.hasPrefix("+ ") {
                        items.append(String(item.dropFirst(2)))
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bullet(items))
                continue
            }

            if trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) != nil {
                var items: [String] = []
                while index < lines.count {
                    let item = lines[index].trimmingCharacters(in: .whitespaces)
                    if item.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) != nil {
                        items.append(item.replacingOccurrences(
                            of: #"^\d+[.)]\s+"#, with: "", options: .regularExpression
                        ))
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.numbered(items))
                continue
            }

            var paragraph: [String] = []
            while index < lines.count {
                let raw = lines[index]
                let trimmedLine = raw.trimmingCharacters(in: .whitespaces)
                if trimmedLine.isEmpty
                    || trimmedLine.hasPrefix("#")
                    || trimmedLine.hasPrefix("```")
                    || trimmedLine.hasPrefix("|")
                    || trimmedLine.hasPrefix(">")
                    || trimmedLine.hasPrefix("- ")
                    || trimmedLine.hasPrefix("* ")
                    || trimmedLine.hasPrefix("+ ")
                    || trimmedLine.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) != nil {
                    break
                }
                paragraph.append(raw)
                index += 1
            }
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            } else {
                index += 1
            }
        }
        return blocks
    }
}

struct MarkdownText: View {
    let text: String
    var compact = false
    @AppStorage("conversationFontScale") private var fontScale = 1.0
    @AppStorage("conversationDensity") private var density = "comfortable"

    private var scale: CGFloat { CGFloat(fontScale) }
    private var bodySize: CGFloat { (compact ? 13 : 14.5) * scale }
    private var comfortable: Bool { density != "compact" }
    private var blockSpacing: CGFloat {
        comfortable ? (compact ? 6 : 10) : (compact ? 4 : 6)
    }
    private var lineGap: CGFloat {
        comfortable ? (compact ? 4 : 5.5) : (compact ? 3 : 4)
    }
    private var listSpacing: CGFloat { comfortable ? 6 : 4 }
    private var listLineGap: CGFloat { comfortable ? 4 : 3 }

    private var blocks: [MarkdownBlock] {
        MarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .font(.system(size: bodySize))
        .foregroundStyle(Color.primary.opacity(0.92))
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let content):
            MarkdownParser.inline(content)
                .lineSpacing(lineGap)
        case .heading(let level, let content):
            MarkdownParser.inline(content)
                .font(Theme.displayFont(headingSize(level)))
                .foregroundStyle(Color.primary)
                .padding(.top, level == 1 ? 5 : 2)
        case .bullet(let items):
            VStack(alignment: .leading, spacing: listSpacing) {
                ForEach(items.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .foregroundStyle(Theme.accent.opacity(0.7))
                        MarkdownParser.inline(items[index])
                            .lineSpacing(listLineGap)
                    }
                }
            }
        case .numbered(let items):
            VStack(alignment: .leading, spacing: listSpacing) {
                ForEach(items.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1).")
                            .foregroundStyle(Theme.accent.opacity(0.75))
                            .monospacedDigit()
                        MarkdownParser.inline(items[index])
                            .lineSpacing(listLineGap)
                    }
                }
            }
        case .code(let code, let language):
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text((language ?? "code").uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.42))
                    Spacer(minLength: 4)
                    Button {
                        copyToPasteboard(code)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .help("复制代码")
                }
                .padding(.horizontal, 10)
                .padding(.top, 7)

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 12 * scale, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                        .padding(.top, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.consoleBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.consoleBorder, lineWidth: 1)
            )
        case .quote(let lines):
            HStack(alignment: .top, spacing: 9) {
                Rectangle()
                    .fill(Theme.accent.opacity(0.45))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(lines.indices, id: \.self) { index in
                        MarkdownParser.inline(lines[index])
                            .lineSpacing(listLineGap)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .padding(.leading, 2)
        case .table(let rows):
            MarkdownTable(rows: rows)
        case .rule:
            Rectangle().fill(Theme.separator).frame(height: 1)
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 23 * scale
        case 2: return 19 * scale
        case 3: return 16 * scale
        default: return 14.5 * scale
        }
    }
}

struct MarkdownTable: View {
    let rows: [[String]]
    @AppStorage("conversationFontScale") private var fontScale = 1.0

    private var columns: Int {
        rows.map(\.count).max() ?? 0
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { rowIndex in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { columnIndex in
                            Text(columnIndex < rows[rowIndex].count ? rows[rowIndex][columnIndex] : "")
                                .font(.system(
                                    size: 12.5 * CGFloat(fontScale),
                                    weight: rowIndex == 0 ? .semibold : .regular
                                ))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    rowIndex == 0
                                        ? Color.primary.opacity(0.065)
                                        : (rowIndex % 2 == 0 ? Color.primary.opacity(0.018) : Color.clear)
                                )
                                .overlay(
                                    Rectangle().stroke(Theme.separator, lineWidth: 0.5)
                                )
                        }
                    }
                }
            }
        }
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
    }
}
