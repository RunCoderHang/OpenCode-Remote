import SwiftUI
import OpenCodeRemoteCore

public struct SidebarView: View {
    @EnvironmentObject private var store: AppStore
    public let onNewSession: () -> Void
    public let onOpenSettings: () -> Void

    @State private var renamingSession: SessionSummary?
    @State private var renameDraft: String = ""
    @State private var deletingSession: SessionSummary?

    public init(onNewSession: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        self.onNewSession = onNewSession
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
                .padding(10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.caption)
                TextField("搜索会话…", text: Binding(
                    get: { store.sessionSearchQuery },
                    set: { store.updateSessionSearch($0) }
                ))
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                if !store.sessionSearchQuery.isEmpty {
                    Button {
                        store.updateSessionSearch("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(OCRTheme.codeBackground)
            .cornerRadius(8)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            HStack {
                Text("会话列表 (\(store.filteredSessions.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button(action: onNewSession) {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .help("新建会话 (⌘N)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)

            if store.filteredSessions.isEmpty {
                OCREmptyStateView(
                    systemImage: "bubble.left.and.text.bubble.right",
                    title: "暂无会话",
                    subtitle: "新建一个会话开始远程驱动 opencode",
                    actionTitle: "新建会话",
                    action: onNewSession
                )
            } else {
                List(selection: Binding(
                    get: { store.selectedSessionID },
                    set: { newID in
                        if let id = newID, id != store.selectedSessionID {
                            Task { await store.selectSession(id) }
                        }
                    }
                )) {
                    ForEach(store.filteredSessions) { session in
                        #if os(macOS)
                        sessionRow(session)
                            .tag(session.id)
                            .contextMenu {
                                sessionContextMenu(session)
                            }
                        #else
                        NavigationLink(value: session.id) {
                            sessionRow(session)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                deletingSession = session
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        #endif
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()
            connectionFooter
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renamingSession != nil },
            set: { if !$0 { renamingSession = nil } }
        )) {
            TextField("会话标题", text: $renameDraft)
            Button("取消", role: .cancel) { renamingSession = nil }
            Button("保存") {
                if let target = renamingSession {
                    Task { await store.renameSession(target.id, newTitle: renameDraft) }
                }
                renamingSession = nil
            }
        }
        .alert("确认删除会话？", isPresented: Binding(
            get: { deletingSession != nil },
            set: { if !$0 { deletingSession = nil } }
        )) {
            Button("取消", role: .cancel) { deletingSession = nil }
            Button("删除", role: .destructive) {
                if let target = deletingSession {
                    Task { await store.deleteSession(target.id) }
                }
                deletingSession = nil
            }
        } message: {
            Text(deletingSession?.displayTitle ?? "")
        }
    }

    private var workspaceHeader: some View {
        Menu {
            Section("工作区项目 (\(store.profile.workspaceRoot))") {
                if store.workspaces.isEmpty {
                    Text(store.activeWorkspacePath)
                }
                ForEach(store.workspaces) { ws in
                    Button {
                        Task { await store.switchWorkspace(to: ws.path) }
                    } label: {
                        HStack {
                            Text(ws.pinned ? "★ \(ws.name)" : ws.name)
                            if let br = ws.branch {
                                Text("(\(br))")
                            }
                            if ws.path == store.activeWorkspacePath {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Divider()
            if !store.worktrees.isEmpty {
                Section("Git Worktrees (WS-04)") {
                    ForEach(store.worktrees) { wt in
                        Button {
                            Task { await store.switchWorkspace(to: wt.directory) }
                        } label: {
                            HStack {
                                Text("⎇ \(wt.displayName)")
                                if wt.directory == store.activeWorkspacePath {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
            }
            Button("置顶/取消置顶当前工作区") {
                store.togglePinWorkspace(store.activeWorkspacePath)
            }
            Button("扫描 Git Worktrees") {
                Task { await store.rescanWorktrees() }
            }
            Button("刷新项目列表") {
                Task { await store.loadWorkspaces() }
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(OCRTheme.accent)
                        .frame(width: 28, height: 28)
                    Text(String(activeWorkspaceName.prefix(1)).uppercased())
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(activeWorkspaceName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(workspaceSubtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(8)
            .background(OCRTheme.codeBackground)
            .cornerRadius(9)
        }
        .buttonStyle(.plain)
    }

    private func sessionRow(_ session: SessionSummary) -> some View {
        let state = store.runState(for: session)
        let dotColor: Color = {
            switch state {
            case .running: return OCRTheme.accentLight
            case .waitingApproval: return OCRTheme.warning
            case .failed, .interrupted: return OCRTheme.danger
            case .idle: return OCRTheme.success.opacity(0.75)
            }
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                PulsingDotView(color: dotColor, isAnimating: state == .running)
                Text(session.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(relativeTimeString(from: session.time.updatedDate))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 6) {
                if let agent = session.agent {
                    Text(agent)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.14))
                        .cornerRadius(4)
                }
                Text(lastSummary(for: session, state: state))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 20)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func sessionContextMenu(_ session: SessionSummary) -> some View {
        Button {
            renameDraft = session.title ?? ""
            renamingSession = session
        } label: {
            Label("重命名", systemImage: "pencil")
        }
        Button {
            let msgs = store.messagesBySession[session.id] ?? []
            let md = SessionMarkdownExporter.render(
                session: session,
                messages: msgs,
                workspacePath: store.activeWorkspacePath
            )
            ClipboardHelper.copy(md)
        } label: {
            Label("复制为 Markdown", systemImage: "doc.on.doc")
        }
        Divider()
        Button(role: .destructive) {
            deletingSession = session
        } label: {
            Label("删除会话", systemImage: "trash")
        }
    }

    private var connectionFooter: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.isSSEConnected ? OCRTheme.success : (store.isReconnecting ? OCRTheme.warning : .secondary))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.profile.username.isEmpty ? "opencode" : store.profile.username)
                    .font(.caption.weight(.semibold))
                Text(store.isSSEConnected ? "实时流已连接" : (store.isReconnecting ? "重连中 (\(store.reconnectAttempt))…" : "未连接"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            #if os(macOS)
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("设置")
            #endif
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var activeWorkspaceName: String {
        (store.activeWorkspacePath as NSString).lastPathComponent
    }

    private var workspaceSubtitle: String {
        if let br = store.vcsInfo?.displayBranch, !br.isEmpty {
            return "⎇ \(br)"
        }
        return store.activeWorkspacePath
    }

    private func lastSummary(for session: SessionSummary, state: SessionRunState) -> String {
        if state == .waitingApproval { return "等待权限批准…" }
        if let last = store.messagesBySession[session.id]?.last {
            let s = last.plainTextSummary
            if !s.isEmpty { return s }
        }
        return state.label
    }

    private func relativeTimeString(from date: Date) -> String {
        let sec = Int(Date().timeIntervalSince(date))
        if sec < 60 { return "刚刚" }
        if sec < 3600 { return "\(sec / 60)m" }
        if sec < 86_400 { return "\(sec / 3600)h" }
        return "\(sec / 86_400)d"
    }
}
