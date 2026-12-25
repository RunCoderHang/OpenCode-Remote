import SwiftUI
import OpenCodeRemoteCore

public struct ToolCallCardView: View {
    public let tool: ChatToolCall
    @State private var isExpanded: Bool = false

    public init(tool: ChatToolCall) {
        self.tool = tool
        _isExpanded = State(initialValue: tool.inlineEditPair != nil || tool.status == .error)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    PulsingDotView(
                        color: statusColor,
                        isAnimating: tool.status == .running || tool.status == .streaming
                    )
                    Text(tool.name)
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .foregroundColor(OCRTheme.accentLight)
                    Text(tool.summaryArgument)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let dur = tool.durationText {
                        Text(dur)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        Text(tool.status.label)
                            .font(.caption2)
                            .foregroundColor(statusColor)
                    }
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    if let edit = tool.inlineEditPair {
                        let diffLines = DiffParser.diffTextPair(oldText: edit.oldText, newText: edit.newText)
                        DiffBlockView(filePath: edit.filePath, lines: diffLines)
                    } else if !tool.formattedInput.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("输入参数")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: true) {
                                Text(tool.formattedInput)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 160)
                        }
                    }

                    if let err = tool.errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(OCRTheme.danger)
                            .textSelection(.enabled)
                    } else if !tool.outputText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("输出")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("复制") {
                                    ClipboardHelper.copy(tool.outputText)
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundColor(OCRTheme.accentLight)
                            }
                            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                                Text(String(tool.outputText.prefix(8000)))
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 220)
                        }
                    }
                }
                .padding(10)
                .background(OCRTheme.codeBackground)
            }
        }
        .background(OCRTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private var statusColor: Color {
        switch tool.status {
        case .streaming, .running: return OCRTheme.accentLight
        case .completed: return OCRTheme.success
        case .error: return OCRTheme.danger
        }
    }
}
