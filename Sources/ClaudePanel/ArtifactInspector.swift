import AppKit
import SwiftUI

struct ArtifactInspector: View {
    @ObservedObject var model: ManagementModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.separator).frame(height: 1)
            preview
            Rectangle().fill(Theme.separator).frame(height: 1)
            list
        }
        .background(Theme.contentBackground)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.accent)
            Text("产物")
                .font(.system(size: 12, weight: .semibold))
            if !model.artifacts.isEmpty {
                Badge(text: "\(model.artifacts.count)")
            }
            if model.artifactsTruncated {
                Badge(text: "部分", color: Theme.orange)
            }
            Spacer()
            HeaderIconButton(systemName: "arrow.clockwise", help: "刷新产物") {
                model.rebuildArtifacts()
            }
            HeaderIconButton(systemName: "xmark", help: "收起产物面板") {
                model.toggleArtifacts()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Theme.contentBackground)
    }

    @ViewBuilder
    private var preview: some View {
        if let file = model.selectedArtifact {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if model.artifactLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let image = model.artifactImage {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 230)
                            .padding(10)
                            .background(Theme.consoleBackground)
                    } else if let text = model.artifactText {
                        ScrollView {
                            Text(text)
                                .font(.system(size: 10.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        .frame(maxHeight: 230)
                        .background(Theme.consoleBackground)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: kindIcon(file.kind))
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(.secondary)
                            Text(model.artifactError ?? "选择一个产物查看预览")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                        }
                        .frame(maxWidth: .infinity, maxHeight: 160)
                    }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 6) {
                    Text(file.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(byteString(file.size))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let host = file.hostPath {
                        Button("Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: host)])
                        }
                        .buttonStyle(LinkButtonStyle())
                        .font(.system(size: 9.5))
                    }
                    Button("复制路径") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(file.path, forType: .string)
                    }
                    .buttonStyle(LinkButtonStyle())
                    .font(.system(size: 9.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(model.loadingArtifacts ? "正在读取产物…" : "AI 还没有写入文件产物")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: 160)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                if model.loadingArtifacts && model.artifacts.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .padding(16)
                }
                ForEach(model.artifacts) { file in
                    row(file)
                }
            }
            .padding(.vertical, 3)
        }
    }

    private func row(_ file: ArtifactFile) -> some View {
        let selected = model.selectedArtifact?.path == file.path
        return Button {
            model.selectArtifact(file)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: kindIcon(file.kind))
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text(byteString(file.size))
                        Text(relativeTime(file.mtime))
                    }
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? Theme.accent.opacity(0.11)
                    : Color.clear
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("复制路径") {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(file.path, forType: .string)
            }
            if let host = file.hostPath {
                Button("在 Finder 显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: host)])
                }
            }
        }
        .help(file.path)
    }

    private func kindIcon(_ kind: String) -> String {
        switch kind {
        case "image": return "photo"
        case "text": return "doc.text"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }

    private func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func relativeTime(_ timestamp: Double) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(
            for: Date(timeIntervalSince1970: timestamp),
            relativeTo: Date()
        )
    }
}
