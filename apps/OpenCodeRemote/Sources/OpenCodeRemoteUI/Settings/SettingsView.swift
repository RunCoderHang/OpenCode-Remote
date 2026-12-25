import SwiftUI
import OpenCodeRemoteCore
#if canImport(AppKit)
import AppKit
#endif

public struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var cacheSizeBytes: Int64 = 0
    @State private var showLogViewer = false
    @State private var showChangePasswordSheet = false
    @State private var passwordChangeToast: String?

    public init() {}

    public var body: some View {
        Form {
            Section("服务器连接 (SET-01)") {
                Picker("连接方式", selection: $store.profile.mode) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                TextField("服务器地址", text: $store.profile.baseURL)
                TextField("工作区根目录", text: $store.profile.workspaceRoot)

                HStack {
                    Button("测试连接") {
                        Task { await store.testServerConnection() }
                    }
                    if store.isTestingConnection {
                        ProgressView().controlSize(.small)
                    } else if let res = store.connectionTestResult {
                        Text("✓ \(res.latencyMs) ms · opencode v\(res.opencodeVersion ?? "?")")
                            .font(.caption)
                            .foregroundColor(OCRTheme.success)
                    }
                }
            }

            Section("外观与偏好 (SET-02 / SET-03)") {
                Picker("外观主题", selection: Binding(
                    get: { store.appearanceMode },
                    set: { store.setAppearanceMode($0) }
                )) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("代码字号", selection: Binding(
                    get: { store.fontScale },
                    set: { store.setFontScale($0) }
                )) {
                    ForEach(FontScaleOption.allCases) { opt in
                        Text(opt.title).tag(opt)
                    }
                }

                if !store.visibleAgents.isEmpty {
                    Picker("默认 Agent", selection: Binding(
                        get: { store.selectedAgentId },
                        set: { newVal in Task { await store.changeActiveAgent(newVal) } }
                    )) {
                        ForEach(store.visibleAgents) { a in
                            Text("\(a.name) (\(a.id))").tag(a.id)
                        }
                    }
                }

                Toggle("文件树忽略 .git / node_modules", isOn: $store.ignoreCommonBuildDirs)
            }

            Section("安全与生物识别解锁 (AUTH-05 / SET-04)") {
                Toggle("启用 \(store.biometricLock.biometryName) 快速解锁", isOn: Binding(
                    get: { store.biometricLock.isEnabled },
                    set: { store.setBiometricLockEnabled($0) }
                ))

                if store.biometricLock.isEnabled {
                    Picker("后台自动锁定时间", selection: Binding(
                        get: { store.biometricLock.timeoutOption },
                        set: { store.setAutoLockTimeout($0) }
                    )) {
                        ForEach(AutoLockTimeoutOption.allCases) { opt in
                            Text(opt.title).tag(opt)
                        }
                    }

                    Button("立即锁定客户端") {
                        store.biometricLock.lockNow()
                    }
                }

                if store.profile.mode == .gateway {
                    HStack {
                        Button("修改网关登录密码… (AUTH-09)") {
                            showChangePasswordSheet = true
                        }
                        if let toast = passwordChangeToast {
                            Spacer()
                            Text(toast)
                                .font(.caption)
                                .foregroundColor(OCRTheme.success)
                        }
                    }
                }
            }

            Section("MCP 服务器状态 (SET-06)") {
                if store.mcpServers.isEmpty {
                    Text("当前项目未配置 MCP 服务器")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(store.mcpServers) { mcp in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(mcp.isConnected ? OCRTheme.success : OCRTheme.warning)
                                        .frame(width: 8, height: 8)
                                    Text(mcp.title ?? mcp.name)
                                        .fontWeight(.medium)
                                    Text(mcp.statusLabel)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                if let err = mcp.status.error, !err.isEmpty {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundColor(OCRTheme.danger)
                                }
                            }
                            Spacer()
                            Button(mcp.isConnected ? "断开" : "连接") {
                                Task { await store.toggleMcpServer(mcp) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Button("刷新 MCP 状态") {
                    Task { await store.loadMcpServers() }
                }
            }

            Section("已保存的权限规则 (PERM-03)") {
                if store.savedPermissions.isEmpty {
                    Text("当前项目暂无“总是允许”权限规则")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(store.savedPermissions) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.action)
                                    .font(.system(.caption, design: .monospaced).weight(.bold))
                                Text(rule.resource)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("删除", role: .destructive) {
                                Task { await store.removeSavedPermission(rule) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Button("刷新权限规则") {
                    Task { await store.loadSavedPermissions() }
                }
            }

            if store.profile.mode == .gateway {
                Section("已登录设备 (AUTH-07)") {
                    if store.devices.isEmpty {
                        Text("暂无设备记录")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.devices) { dev in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(dev.name)
                                            .fontWeight(.medium)
                                        if dev.current {
                                            Text("当前设备")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(OCRTheme.success.opacity(0.16))
                                                .foregroundColor(OCRTheme.success)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text("\(dev.platform) · IP \(dev.lastIp ?? "-")")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if !dev.current {
                                    Button("注销", role: .destructive) {
                                        Task { await store.revokeRemoteDevice(dev) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    Button("刷新设备列表") {
                        Task { await store.loadDevices() }
                    }
                }
            }

            Section("服务端信息 (SET-05)") {
                LabeledContent("opencode 版本", value: store.serverInfo?.version ?? "—")
                LabeledContent("服务端主机", value: store.serverInfo?.hostname ?? "—")
                LabeledContent("当前项目", value: store.activeWorkspacePath)
                LabeledContent("SSE 实时状态", value: store.isSSEConnected ? "在线" : "重连中")
            }

            Section("缓存、诊断日志与账号 (SET-07)") {
                HStack {
                    Text("本地会话缓存")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: cacheSizeBytes, countStyle: .file))
                        .foregroundColor(.secondary)
                    Button("清除") {
                        store.cacheStore.clearSessionCache()
                        cacheSizeBytes = store.cacheStore.approximateSizeBytes()
                    }
                }

                HStack {
                    Text("诊断日志 (\(store.logger.recentEntries().count) 条)")
                    Spacer()
                    Button("查看") {
                        showLogViewer = true
                    }
                    Button("复制日志") {
                        ClipboardHelper.copy(store.logger.exportText())
                    }
                    #if os(macOS)
                    Button("导出 .log…") {
                        exportLogFileMac()
                    }
                    #endif
                }

                Button(role: .destructive) {
                    Task { await store.performLogout() }
                } label: {
                    Text("退出登录")
                        .fontWeight(.semibold)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            cacheSizeBytes = store.cacheStore.approximateSizeBytes()
            Task {
                await store.loadDevices()
                await store.loadSavedPermissions()
                await store.loadMcpServers()
                await store.loadSessionStats()
            }
        }
        .sheet(isPresented: $showChangePasswordSheet) {
            ChangePasswordSheet {
                passwordChangeToast = "✓ 密码已修改，其他设备已下线"
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $showLogViewer) {
            VStack(spacing: 0) {
                HStack {
                    Text("诊断日志 (SET-07)")
                        .font(.headline)
                    Spacer()
                    Button("清空") {
                        store.logger.clear()
                    }
                    Button("复制") {
                        ClipboardHelper.copy(store.logger.exportText())
                    }
                    Button("关闭") {
                        showLogViewer = false
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                Divider()
                ScrollView {
                    Text(store.logger.exportText())
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
            .frame(minWidth: 540, minHeight: 380)
        }
    }

    #if os(macOS)
    private func exportLogFileMac() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "opencode-remote.log"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? Data(store.logger.exportText().utf8).write(to: url, options: .atomic)
        }
    }
    #endif
}

private struct ChangePasswordSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let onSuccess: () -> Void

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorText: String?
    @State private var isSubmitting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("修改登录密码 (AUTH-09)")
                .font(.headline)
            Text("修改成功后，除当前设备外的所有其他已登录设备将立即下线。")
                .font(.caption)
                .foregroundColor(.secondary)

            if let err = errorText {
                Text(err)
                    .font(.caption)
                    .foregroundColor(OCRTheme.danger)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OCRTheme.danger.opacity(0.12))
                    .cornerRadius(7)
            }

            SecureField("当前旧密码", text: $currentPassword)
                .textFieldStyle(.roundedBorder)
            SecureField("新密码（至少 8 位）", text: $newPassword)
                .textFieldStyle(.roundedBorder)
            SecureField("再次确认新密码", text: $confirmPassword)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button {
                    submit()
                } label: {
                    HStack(spacing: 6) {
                        if isSubmitting { ProgressView().controlSize(.small) }
                        Text("确认修改")
                            .fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .disabled(currentPassword.isEmpty || newPassword.count < 8 || confirmPassword.isEmpty || isSubmitting)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(minWidth: 360, idealWidth: 420)
    }

    private func submit() {
        guard newPassword == confirmPassword else {
            errorText = "两次输入的新密码不一致"
            return
        }
        errorText = nil
        isSubmitting = true
        Task {
            do {
                try await store.changeAccountPassword(currentPassword: currentPassword, newPassword: newPassword)
                isSubmitting = false
                onSuccess()
                dismiss()
            } catch {
                isSubmitting = false
                errorText = error.localizedDescription
            }
        }
    }
}
