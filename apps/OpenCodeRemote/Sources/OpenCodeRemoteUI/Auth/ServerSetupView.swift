import SwiftUI
import OpenCodeRemoteCore

public struct ServerSetupView: View {
    @EnvironmentObject private var store: AppStore

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [OCRTheme.accent, OCRTheme.accentLight],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 54, height: 54)
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("OpenCode Remote")
                            .font(.title2.bold())
                        Text("连接服务器上的 opencode 服务")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("连接方式")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    ForEach(ConnectionMode.allCases) { mode in
                        Button {
                            store.profile.mode = mode
                            store.connectionTestResult = nil
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.primary)
                                    Text(mode.subtitle)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: store.profile.mode == mode ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(store.profile.mode == mode ? OCRTheme.accent : .secondary)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(
                                        store.profile.mode == mode ? OCRTheme.accent : Color.secondary.opacity(0.25),
                                        lineWidth: store.profile.mode == mode ? 1.5 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("服务器地址")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    TextField("http://127.0.0.1:8080 或 https://oc.example.com", text: $store.profile.baseURL)
                        .textFieldStyle(.roundedBorder)
                        .disableAutocorrection(true)
                    Text("无域名过渡阶段：先在终端运行 ssh -N -L 8080:127.0.0.1:8080 root@<your-server-ip>，此处保持 http://127.0.0.1:8080")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("远端工作区根目录")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    TextField("/data/opencode-workspace", text: $store.profile.workspaceRoot)
                        .textFieldStyle(.roundedBorder)
                        .disableAutocorrection(true)
                }

                if let result = store.connectionTestResult {
                    HStack(spacing: 8) {
                        Image(systemName: result.opencodeUp ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(result.opencodeUp ? OCRTheme.success : OCRTheme.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("连接成功 · 延迟 \(result.latencyMs) ms")
                                .font(.caption.weight(.semibold))
                            Text(summaryText(for: result))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background((result.opencodeUp ? OCRTheme.success : OCRTheme.warning).opacity(0.12))
                    .cornerRadius(8)
                }

                if let err = store.authErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundColor(OCRTheme.danger)
                        Text(err)
                            .font(.caption)
                            .foregroundColor(OCRTheme.danger)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OCRTheme.danger.opacity(0.12))
                    .cornerRadius(8)
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await store.testServerConnection() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isTestingConnection {
                                ProgressView().controlSize(.small)
                            }
                            Text("测试连接")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isTestingConnection)

                    Button {
                        Task { await store.completeSetupAndProceedToLogin() }
                    } label: {
                        Text("下一步")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OCRTheme.accent)
                }
            }
            .padding(28)
            .frame(maxWidth: 460)
            .background(OCRTheme.cardBackground)
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summaryText(for res: ConnectionTestResult) -> String {
        var parts: [String] = []
        if let oc = res.opencodeVersion {
            parts.append("opencode v\(oc)")
        } else {
            parts.append(res.opencodeUp ? "opencode 在线" : "opencode 未就绪")
        }
        if let gw = res.gatewayVersion {
            parts.append("网关 v\(gw)")
        }
        return parts.joined(separator: " · ")
    }
}
