import SwiftUI
import OpenCodeRemoteCore

public struct TerminalPaneView: View {
    private enum TerminalMode: String, CaseIterable, Identifiable {
        case singleCommand = "单条命令"
        case interactivePTY = "交互 PTY"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: AppStore
    @State private var mode: TerminalMode = .singleCommand

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("模式", selection: $mode) {
                    ForEach(TerminalMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 165)

                Spacer()

                if mode == .singleCommand {
                    if !store.terminalRecords.isEmpty {
                        Button("清屏") {
                            store.terminalRecords.removeAll()
                        }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                    }
                } else {
                    if store.ptyController.isConnected {
                        Button("^C") {
                            Task { await store.ptyController.sendCtrlC() }
                        }
                        .font(.system(.caption2, design: .monospaced).weight(.bold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("发送 Ctrl+C 中断信号")

                        Button("断开") {
                            Task { await store.disconnectInteractivePTY() }
                        }
                        .font(.caption2)
                        .foregroundColor(OCRTheme.danger)
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            Task { await store.connectInteractivePTY() }
                        } label: {
                            Text(store.ptyController.isConnecting ? "连接中…" : "连接 PTY")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OCRTheme.accent)
                        .controlSize(.small)
                        .disabled(store.ptyController.isConnecting)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            if mode == .singleCommand {
                singleCommandBody
            } else {
                interactivePTYBody
            }
        }
    }

    // MARK: - TERM-01 Single Command Mode

    private var singleCommandBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    if store.terminalRecords.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("单条命令执行 (TERM-01)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Text("目录：\(store.activeWorkspacePath)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                            HStack(spacing: 6) {
                                quickCmdChip("git status -s")
                                quickCmdChip("ls -la")
                                quickCmdChip("git log -n 5 --oneline")
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(store.terminalRecords) { rec in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text("$ \(rec.command)")
                                            .font(.system(size: store.fontScale.codeFontSize, design: .monospaced).weight(.bold))
                                            .foregroundColor(OCRTheme.accentLight)
                                            .textSelection(.enabled)
                                        Spacer()
                                        if rec.isRunning {
                                            ProgressView().controlSize(.small)
                                            Button("中断") {
                                                Task { await store.interruptTerminalCommand(rec.id) }
                                            }
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(OCRTheme.danger)
                                            .buttonStyle(.plain)
                                        } else if let code = rec.exitCode {
                                            Text(code == 0 ? "✓ 0" : "✗ \(code)")
                                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                                .foregroundColor(code == 0 ? OCRTheme.success : OCRTheme.danger)
                                        }
                                    }

                                    if !rec.output.isEmpty {
                                        Text(rec.output)
                                            .font(.system(size: store.fontScale.codeFontSize - 0.5, design: .monospaced))
                                            .foregroundColor(Color(white: 0.88))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(10)
                                .background(Color.black.opacity(0.82))
                                .cornerRadius(8)
                                .id(rec.id)
                            }
                            Color.clear.frame(height: 1).id("__term_bottom__")
                        }
                        .padding(10)
                    }
                }
                .onChange(of: store.terminalRecords.count) { _ in
                    proxy.scrollTo("__term_bottom__", anchor: .bottom)
                }
                .onChange(of: store.terminalRecords.last?.output.count ?? 0) { _ in
                    proxy.scrollTo("__term_bottom__", anchor: .bottom)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Text("$")
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundColor(OCRTheme.accentLight)
                TextField("输入单条 shell 命令回车执行…", text: $store.terminalCommandInput)
                    .textFieldStyle(.plain)
                    .font(.system(.caption, design: .monospaced))
                    .disableAutocorrection(true)
                    .onSubmit {
                        Task { await store.executeTerminalCommand() }
                    }
                Button {
                    Task { await store.executeTerminalCommand() }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .controlSize(.small)
                .disabled(store.terminalCommandInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(OCRTheme.cardBackground)
        }
    }

    // MARK: - TERM-02 Interactive WebSocket PTY Mode

    private var interactivePTYBody: some View {
        VStack(spacing: 0) {
            if let err = store.ptyController.lastError {
                HStack {
                    Text(err)
                        .font(.caption2)
                        .foregroundColor(OCRTheme.danger)
                    Spacer()
                    Button("关闭") { store.ptyController.lastError = nil }
                        .font(.caption2)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(OCRTheme.danger.opacity(0.12))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    if !store.ptyController.isConnected && store.ptyController.transcript.isEmpty {
                        OCREmptyStateView(
                            systemImage: "apple.terminal",
                            title: "交互式远端 PTY 终端 (TERM-02)",
                            subtitle: "基于 WebSocket 持久伪终端会话，保留上下文目录与环境变量。",
                            actionTitle: "开启交互式终端",
                            action: { Task { await store.connectInteractivePTY() } }
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(store.ptyController.transcript.isEmpty ? "已连接远端 PTY，输入命令开始交互…\n" : store.ptyController.transcript)
                                .font(.system(size: store.fontScale.codeFontSize - 0.5, design: .monospaced))
                                .foregroundColor(Color(red: 0.85, green: 0.92, blue: 0.86))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                            Color.clear.frame(height: 1).id("__pty_bottom__")
                        }
                    }
                }
                .background(Color(red: 0.05, green: 0.06, blue: 0.08))
                .onChange(of: store.ptyController.transcript.count) { _ in
                    proxy.scrollTo("__pty_bottom__", anchor: .bottom)
                }
            }

            Divider()

            HStack(spacing: 6) {
                Circle()
                    .fill(store.ptyController.isConnected ? OCRTheme.success : .secondary)
                    .frame(width: 7, height: 7)

                TextField(
                    store.ptyController.isConnected ? "输入命令发送到 PTY…" : "请先点击右上角「连接 PTY」",
                    text: Binding(
                        get: { store.ptyController.inputLine },
                        set: { store.ptyController.inputLine = $0 }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(.caption, design: .monospaced))
                .disableAutocorrection(true)
                .disabled(!store.ptyController.isConnected)
                .onSubmit {
                    Task { await store.ptyController.sendCurrentLine() }
                }

                Button {
                    store.ptyController.recallPreviousCommand()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .disabled(!store.ptyController.isConnected)
                .help("上一条历史命令")

                Button {
                    store.ptyController.clearTranscript()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空屏幕输出")

                Button("发送") {
                    Task { await store.ptyController.sendCurrentLine() }
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .controlSize(.small)
                .disabled(!store.ptyController.isConnected)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(OCRTheme.cardBackground)
        }
    }

    private func quickCmdChip(_ cmd: String) -> some View {
        Button {
            Task { await store.executeTerminalCommand(cmd) }
        } label: {
            Text(cmd)
                .font(.system(.caption2, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(OCRTheme.codeBackground)
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}
