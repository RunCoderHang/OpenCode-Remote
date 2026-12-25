import SwiftUI
import OpenCodeRemoteCore

public struct TodoProgressBarView: View {
    public let todos: [SessionTodoItem]
    @State private var isExpanded = false

    public init(todos: [SessionTodoItem]) {
        self.todos = todos
    }

    private var completedCount: Int {
        todos.filter(\.isCompleted).count
    }

    private var progressRatio: Double {
        guard !todos.isEmpty else { return 0 }
        return Double(completedCount) / Double(todos.count)
    }

    private var currentActiveTitle: String {
        if let active = todos.first(where: { $0.status == .inProgress }) {
            return active.content
        }
        if completedCount == todos.count {
            return "全部已完成"
        }
        return todos.first(where: { $0.status == .pending })?.content ?? ""
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "checklist")
                            .foregroundColor(OCRTheme.accentLight)
                            .font(.caption)
                        Text("Todo \(completedCount)/\(todos.count)")
                            .font(.caption.weight(.bold))
                        if !currentActiveTitle.isEmpty {
                            Text("· \(currentActiveTitle)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.18))
                            Capsule()
                                .fill(completedCount == todos.count ? OCRTheme.success : OCRTheme.accent)
                                .frame(width: geo.size.width * progressRatio)
                        }
                    }
                    .frame(height: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(todos) { item in
                        HStack(spacing: 8) {
                            Image(systemName: statusIcon(for: item.status))
                                .foregroundColor(statusColor(for: item.status))
                                .font(.caption)
                            Text(item.content)
                                .font(.caption)
                                .strikethrough(item.status == .completed || item.status == .cancelled)
                                .foregroundColor(item.status == .completed ? .secondary : .primary)
                            Spacer()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(OCRTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .cornerRadius(9)
    }

    private func statusIcon(for status: SessionTodoItem.Status) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .inProgress: return "arrow.triangle.2.circlepath.circle.fill"
        case .cancelled: return "minus.circle"
        case .pending: return "circle"
        }
    }

    private func statusColor(for status: SessionTodoItem.Status) -> Color {
        switch status {
        case .completed: return OCRTheme.success
        case .inProgress: return OCRTheme.accentLight
        case .cancelled, .pending: return .secondary
        }
    }
}
