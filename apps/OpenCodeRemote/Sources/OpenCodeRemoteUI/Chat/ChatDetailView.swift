import SwiftUI
import OpenCodeRemoteCore
#if canImport(AppKit)
import AppKit
#endif

public struct ChatDetailView: View {
    @EnvironmentObject private var store: AppStore
    public let onNewSession: () -> Void
    @State private var exportCopiedNotice = false

    public init(onNewSession: @escaping () -> Void) {
        self.onNewSession = onNewSession
    }

    public var body: some View {
        VStack(spacing: 0) {
            chatHeader
            Divider()
            statusBanners

            let todos = store.currentSessionTodos
            if !todos.isEmpty {
                TodoProgressBarView(todos: todos)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            if let session = store.selectedSession {
                ScrollViewReader { proxy in
                    ScrollView {
                        if store.currentMessages.isEmpty {
                            OCREmptyStateView(
                                systemImage: "sparkles.rectangle.stack",
                                title: session.displayTitle,
                                subtitle: "在下方输入你的需求，输入 / 查看命令，输入 @ 引用远端文件。"
                            )
                            .padding(.top, 60)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(store.currentMessages) { msg in
                                    MessageRowView(message: msg)
                                        .id(msg.id)
                                }
                                Color.clear
                                    .frame(height: 1)
                                    .id("__bottom__")
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 16)
                        }
                    }
                    .onAppear {
                        DispatchQueue.main.async {
                            proxy.scrollTo("__bottom__", anchor: .bottom)
                        }
                    }
                    .onChange(of: store.selectedSessionID) { _ in
                        DispatchQueue.main.async {
                            proxy.scrollTo("__bottom__", anchor: .bottom)
                        }
                    }
                    .onChange(of: store.currentMessages.count) { _ in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("__bottom__", anchor: .bottom)
                        }
                    }
                    .onChange(of: lastMessageActivitySignature) { _ in
                        proxy.scrollTo("__bottom__", anchor: .bottom)
                    }
                }
            } else {
                OCREmptyStateView(
                    systemImage: "terminal",
                    title: "选择或新建一个会话",
                    subtitle: "当前工作区：\(store.activeWorkspacePath)",
                    actionTitle: "新建会话",
                    action: onNewSession
                )
            }

            Divider()
            ComposerView()
        }
    }

    private var chatHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.selectedSession?.displayTitle ?? "未选择会话")
                    .font(.headline)
                    .lineLimit(1)
                if let sid = store.selectedSession?.id {
                    Text(sid)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if exportCopiedNotice {
                Text("已复制 Markdown")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(OCRTheme.success)
            }
            if let session = store.selectedSession {
                Menu {
                    Button {
                        if let md = store.exportCurrentSessionMarkdown() {
                            ClipboardHelper.copy(md)
                            exportCopiedNotice = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                exportCopiedNotice = false
                            }
                        }
                    } label: {
                        Label("复制为 Markdown", systemImage: "doc.on.doc")
                    }

                    #if os(macOS)
                    Button {
                        saveMarkdownFileMac()
                    } label: {
                        Label("导出 Markdown 文件…", systemImage: "square.and.arrow.up")
                    }
                    #endif
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline)
                }
                .ocrBorderlessMenu()
                .fixedSize()
                .help("分享 / 导出会话 (SES-03)")

                let state = store.runState(for: session)
                StatusPillView(state: state)
                if state == .running {
                    Button("中断") {
                        Task { await store.interruptCurrentSession() }
                    }
                    .buttonStyle(.bordered)
                    .tint(OCRTheme.danger)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    #if os(macOS)
    private func saveMarkdownFileMac() {
        guard let md = store.exportCurrentSessionMarkdown(),
              let session = store.selectedSession else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(session.displayTitle).md"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? Data(md.utf8).write(to: url, options: .atomic)
        }
    }
    #endif

    private var lastMessageActivitySignature: String {
        guard let last = store.currentMessages.last else { return "" }
        let partsSig = last.parts.map { part -> String in
            switch part {
            case .text(let ord, let t): return "t\(ord):\(t.count)"
            case .reasoning(let ord, let r, _): return "r\(ord):\(r.count)"
            case .tool(let tc): return "c\(tc.id):\(tc.status.rawValue):\(tc.outputText.count)"
            }
        }.joined(separator: "|")
        return "\(last.id)#\(partsSig)"
    }

    @ViewBuilder
    private var statusBanners: some View {
        if store.isReconnecting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("连接已断开，正在重连（第 \(store.reconnectAttempt) 次）… 恢复后自动补齐消息")
                    .font(.caption.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(OCRTheme.warning.opacity(0.16))
            .foregroundColor(OCRTheme.warning)
        }

        if let err = store.lastErrorBanner {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(err)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("关闭") {
                    store.lastErrorBanner = nil
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(OCRTheme.danger.opacity(0.14))
            .foregroundColor(OCRTheme.danger)
        }
    }
}
