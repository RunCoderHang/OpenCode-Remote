import SwiftUI
import OpenCodeRemoteCore

public struct CommandPaletteSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""

    public init() {}

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var matchingSessions: [SessionSummary] {
        guard !trimmedQuery.isEmpty else { return Array(store.sessions.prefix(6)) }
        return store.sessions.filter { $0.displayTitle.lowercased().contains(trimmedQuery) }
    }

    private var matchingWorkspaces: [WorkspaceProject] {
        guard !trimmedQuery.isEmpty else { return store.workspaces }
        return store.workspaces.filter { $0.name.lowercased().contains(trimmedQuery) || $0.path.lowercased().contains(trimmedQuery) }
    }

    private var matchingModels: [ModelInfo] {
        guard !trimmedQuery.isEmpty else { return Array(store.models.prefix(4)) }
        return store.models.filter { $0.name.lowercased().contains(trimmedQuery) || $0.id.lowercased().contains(trimmedQuery) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("搜索会话、切换工作区、模型或快捷操作…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.body)
                Button("ESC") {
                    dismiss()
                }
                .font(.caption2)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(14)

            Divider()

            List {
                Section("快捷操作") {
                    paletteRow(icon: "square.and.pencil", title: "新建会话", shortcut: "⌘N") {
                        dismiss()
                        Task { await store.createNewSession() }
                    }
                    paletteRow(icon: "terminal", title: "打开远程终端面板", shortcut: "⌘3") {
                        store.showInspector = true
                        store.inspectorTab = .terminal
                        dismiss()
                    }
                    if store.selectedSession != nil {
                        paletteRow(icon: "doc.on.doc", title: "复制当前会话为 Markdown", shortcut: nil) {
                            if let md = store.exportCurrentSessionMarkdown() {
                                ClipboardHelper.copy(md)
                            }
                            dismiss()
                        }
                    }
                    if store.biometricLock.isEnabled {
                        paletteRow(icon: "lock.fill", title: "立即锁定客户端", shortcut: nil) {
                            store.biometricLock.lockNow()
                            dismiss()
                        }
                    }
                }

                if !matchingWorkspaces.isEmpty {
                    Section("切换工作区") {
                        ForEach(matchingWorkspaces) { ws in
                            paletteRow(
                                icon: ws.path == store.activeWorkspacePath ? "checkmark.circle.fill" : "folder",
                                title: ws.name,
                                shortcut: ws.branch
                            ) {
                                dismiss()
                                Task { await store.switchWorkspace(to: ws.path) }
                            }
                        }
                    }
                }

                if !matchingSessions.isEmpty {
                    Section("切换会话") {
                        ForEach(matchingSessions.prefix(8)) { s in
                            paletteRow(
                                icon: "bubble.left.and.bubble.right",
                                title: s.displayTitle,
                                shortcut: s.agent
                            ) {
                                dismiss()
                                Task { await store.selectSession(s.id) }
                            }
                        }
                    }
                }

                if !matchingModels.isEmpty {
                    Section("切换模型") {
                        ForEach(matchingModels.prefix(6), id: \.uniqueKey) { m in
                            paletteRow(
                                icon: "sparkles",
                                title: m.name,
                                shortcut: m.providerID
                            ) {
                                dismiss()
                                Task { await store.changeActiveModel(m.asRef) }
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 420, idealWidth: 540, minHeight: 380, idealHeight: 460)
    }

    private func paletteRow(icon: String, title: String, shortcut: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundColor(OCRTheme.accentLight)
                    .frame(width: 18)
                Text(title)
                    .lineLimit(1)
                Spacer()
                if let shortcut = shortcut {
                    Text(shortcut)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
