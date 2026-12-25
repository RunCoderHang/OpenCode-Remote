import SwiftUI
import OpenCodeRemoteCore

public struct MessageRowView: View {
    @EnvironmentObject private var store: AppStore
    public let message: ChatMessage
    @State private var showRevertConfirm = false

    public init(message: ChatMessage) {
        self.message = message
    }

    public var body: some View {
        Group {
            switch message.role {
            case .user:
                userBubble
            case .assistant:
                assistantTurn
            case .system:
                systemNotice
            }
        }
        .alert("确认撤销到这条消息？", isPresented: $showRevertConfirm) {
            Button("取消", role: .cancel) {}
            Button("撤销并回滚文件", role: .destructive) {
                Task { await store.revertToMessage(message) }
            }
        } message: {
            Text("该消息之后的会话步骤及对应工作区文件改动将被回滚。")
        }
    }

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(message.parts) { part in
                    if case .text(_, let text) = part {
                        Text(text)
                            .foregroundColor(.white)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(OCRTheme.accent.opacity(message.isOptimistic ? 0.72 : 1.0))
                            .cornerRadius(14)
                            .contextMenu {
                                messageActionsMenu
                            }
                    }
                }
                HStack(spacing: 10) {
                    if message.isOptimistic {
                        Text("发送中…")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        Menu {
                            messageActionsMenu
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 4)
                        }
                        .ocrBorderlessMenu()
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var assistantTurn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(OCRTheme.accent)
                        .frame(width: 18, height: 18)
                    Text("◆")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                }
                Text(headerLabel)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()

                Menu {
                    messageActionsMenu
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            ForEach(message.parts) { part in
                switch part {
                case .reasoning(_, let text, let dur):
                    if !text.isEmpty {
                        ReasoningBlockView(text: text, durationSeconds: dur)
                    }
                case .text(_, let text):
                    if !text.isEmpty {
                        MarkdownBlocksView(markdown: text, codeFontSize: store.fontScale.codeFontSize)
                    }
                case .tool(let tool):
                    ToolCallCardView(tool: tool)
                }
            }

            if let err = message.errorText, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(OCRTheme.danger)
                    Text(err)
                        .font(.caption)
                        .foregroundColor(OCRTheme.danger)
                        .textSelection(.enabled)
                }
                .padding(8)
                .background(OCRTheme.danger.opacity(0.1))
                .cornerRadius(8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            messageActionsMenu
        }
    }

    @ViewBuilder
    private var messageActionsMenu: some View {
        Button {
            ClipboardHelper.copy(fullCopyText)
        } label: {
            Label("复制内容", systemImage: "doc.on.doc")
        }

        Button {
            Task { await store.regenerateFromMessage(message) }
        } label: {
            Label("重新生成", systemImage: "arrow.clockwise")
        }

        Button {
            Task { await store.forkFromMessage(message) }
        } label: {
            Label("从此处分叉新会话", systemImage: "arrow.triangle.branch")
        }

        if message.id.hasPrefix("msg_") {
            Divider()
            Button(role: .destructive) {
                showRevertConfirm = true
            } label: {
                Label("撤销至此处 (Revert)", systemImage: "arrow.uturn.backward")
            }
        }
    }

    private var fullCopyText: String {
        var chunks: [String] = []
        for p in message.parts {
            if case .text(_, let t) = p, !t.isEmpty {
                chunks.append(t)
            }
        }
        return chunks.isEmpty ? message.plainTextSummary : chunks.joined(separator: "\n\n")
    }

    private var systemNotice: some View {
        HStack(spacing: 6) {
            if let err = message.errorText {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundColor(OCRTheme.danger)
                Text(err)
                    .font(.caption)
                    .foregroundColor(OCRTheme.danger)
            } else {
                Image(systemName: "info.circle")
                    .foregroundColor(.secondary)
                Text(message.plainTextSummary)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.1))
        .clipShape(Capsule())
        .frame(maxWidth: .infinity)
    }

    private var headerLabel: String {
        var chunks: [String] = []
        if let agent = message.agent { chunks.append(agent) }
        if let model = message.model { chunks.append(model.id) }
        let date = Date(timeIntervalSince1970: message.createdAtMs / 1000.0)
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        chunks.append(fmt.string(from: date))
        return chunks.joined(separator: " · ")
    }
}

private struct ReasoningBlockView: View {
    let text: String
    let durationSeconds: Int?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Text(durationSeconds.map { "思考了 \($0) 秒" } ?? "思考过程")
                        .font(.caption)
                }
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.3))
                            .frame(width: 2)
                    }
            }
        }
    }
}

private struct MarkdownBlocksView: View {
    let markdown: String
    let codeFontSize: Double

    private enum Segment: Identifiable {
        case prose(id: Int, text: String)
        case code(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .prose(let i, _): return i
            case .code(let i, _, _): return i
            }
        }
    }

    private var segments: [Segment] {
        var result: [Segment] = []
        let lines = markdown.components(separatedBy: "\n")
        var inCode = false
        var lang = ""
        var buffer: [String] = []
        var idx = 0

        for line in lines {
            if line.hasPrefix("```") {
                if inCode {
                    result.append(.code(id: idx, language: lang, code: buffer.joined(separator: "\n")))
                    idx += 1
                    buffer.removeAll()
                    lang = ""
                    inCode = false
                } else {
                    if !buffer.isEmpty {
                        let txt = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
                        if !txt.isEmpty {
                            result.append(.prose(id: idx, text: txt))
                            idx += 1
                        }
                        buffer.removeAll()
                    }
                    lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            if inCode {
                result.append(.code(id: idx, language: lang, code: buffer.joined(separator: "\n")))
            } else {
                let txt = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
                if !txt.isEmpty {
                    result.append(.prose(id: idx, text: txt))
                }
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(segments) { seg in
                switch seg {
                case .prose(_, let text):
                    if let attr = try? AttributedString(
                        markdown: text,
                        options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    ) {
                        Text(attr)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    } else {
                        Text(text)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    }

                case .code(_, let language, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(language.isEmpty ? "code" : language)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("复制") {
                                ClipboardHelper.copy(code)
                            }
                            .font(.caption2)
                            .buttonStyle(.plain)
                            .foregroundColor(OCRTheme.accentLight)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.1))

                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(code)
                                .font(.system(size: codeFontSize, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(10)
                        }
                    }
                    .background(OCRTheme.codeBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                    .cornerRadius(8)
                }
            }
        }
    }
}
