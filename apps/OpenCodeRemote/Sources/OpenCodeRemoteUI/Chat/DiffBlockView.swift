import SwiftUI
import OpenCodeRemoteCore

public struct DiffBlockView: View {
    public let filePath: String
    public let lines: [DiffLine]

    @State private var sideBySide: Bool = false

    public init(filePath: String, lines: [DiffLine]) {
        self.filePath = filePath
        self.lines = lines
    }

    private var additionsCount: Int {
        lines.filter { $0.kind == .added }.count
    }

    private var deletionsCount: Int {
        lines.filter { $0.kind == .removed }.count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.badge.gearshape")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(filePath)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 4) {
                    Text("+\(additionsCount)")
                        .foregroundColor(OCRTheme.success)
                    Text("-\(deletionsCount)")
                        .foregroundColor(OCRTheme.danger)
                }
                .font(.system(.caption2, design: .monospaced).weight(.semibold))

                Button {
                    sideBySide.toggle()
                } label: {
                    Text(sideBySide ? "双栏" : "单栏")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.1))

            Divider()

            ScrollView(.horizontal, showsIndicators: true) {
                if sideBySide {
                    sideBySideContent
                } else {
                    unifiedContent
                }
            }
        }
        .background(OCRTheme.codeBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .cornerRadius(8)
    }

    private var unifiedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.prefix(300)) { line in
                HStack(spacing: 0) {
                    Text(line.oldLineNumber.map(String.init) ?? "")
                        .frame(width: 34, alignment: .trailing)
                        .foregroundColor(.secondary)
                        .padding(.trailing, 4)
                    Text(line.newLineNumber.map(String.init) ?? "")
                        .frame(width: 34, alignment: .trailing)
                        .foregroundColor(.secondary)
                        .padding(.trailing, 6)
                    Text(prefixSymbol(for: line.kind))
                        .foregroundColor(prefixColor(for: line.kind))
                        .frame(width: 14)
                    Text(line.text)
                        .textSelection(.enabled)
                        .padding(.trailing, 12)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.vertical, 1.5)
                .background(rowBackground(for: line.kind))
            }
        }
        .frame(minWidth: 420, alignment: .leading)
    }

    private var sideBySideContent: some View {
        let rows = DiffParser.toSideBySide(Array(lines.prefix(250)))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text(row.leftNumber.map(String.init) ?? "")
                            .frame(width: 32, alignment: .trailing)
                            .foregroundColor(.secondary)
                        Text(row.leftText ?? "")
                            .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 1.5)
                    .padding(.horizontal, 6)
                    .background(rowBackground(for: row.leftKind))

                    Divider()

                    HStack(spacing: 4) {
                        Text(row.rightNumber.map(String.init) ?? "")
                            .frame(width: 32, alignment: .trailing)
                            .foregroundColor(.secondary)
                        Text(row.rightText ?? "")
                            .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 1.5)
                    .padding(.horizontal, 6)
                    .background(rowBackground(for: row.rightKind))
                }
                .font(.system(size: 12, design: .monospaced))
            }
        }
    }

    private func prefixSymbol(for kind: DiffLine.Kind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "-"
        case .header: return "@"
        case .context: return " "
        }
    }

    private func prefixColor(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return OCRTheme.success
        case .removed: return OCRTheme.danger
        case .header: return OCRTheme.accentLight
        case .context: return .secondary
        }
    }

    private func rowBackground(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: return OCRTheme.diffAddedBackground
        case .removed: return OCRTheme.diffRemovedBackground
        case .header: return OCRTheme.accent.opacity(0.08)
        case .context: return .clear
        }
    }
}
