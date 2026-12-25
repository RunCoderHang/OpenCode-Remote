import SwiftUI
import OpenCodeRemoteCore

public struct LoginView: View {
    @EnvironmentObject private var store: AppStore
    public let totpTicket: String?

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var totpCode: String = ""

    public init(totpTicket: String?) {
        self.totpTicket = totpTicket
    }

    public var body: some View {
        VStack {
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(OCRTheme.accent)
                            .frame(width: 44, height: 44)
                        Image(systemName: totpTicket == nil ? "lock.shield.fill" : "key.radiowaves.forward.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(totpTicket == nil ? "账号登录" : "两步验证 (TOTP)")
                            .font(.title3.bold())
                        HStack(spacing: 6) {
                            Text(store.profile.baseURL)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Button("更换") {
                                store.returnToServerSetup()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundColor(OCRTheme.accentLight)
                        }
                    }
                }

                Divider()

                if store.lockoutRemainingSeconds > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .foregroundColor(OCRTheme.warning)
                        Text("登录暂时锁定，请等待 \(formatCountdown(store.lockoutRemainingSeconds)) 后重试")
                            .font(.caption.weight(.medium))
                            .foregroundColor(OCRTheme.warning)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(OCRTheme.warning.opacity(0.14))
                    .cornerRadius(8)
                } else if let err = store.authErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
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

                if let ticket = totpTicket {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("6 位动态验证码")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        TextField("000000", text: $totpCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.title3, design: .monospaced))
                            .onSubmit {
                                submitTotp(ticket: ticket)
                            }
                    }

                    HStack(spacing: 10) {
                        Button("返回密码登录") {
                            store.route = .login
                        }
                        .buttonStyle(.bordered)

                        Button {
                            submitTotp(ticket: ticket)
                        } label: {
                            HStack {
                                if store.isSubmittingAuth { ProgressView().controlSize(.small) }
                                Text("验证并进入")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OCRTheme.accent)
                        .disabled(totpCode.trimmingCharacters(in: .whitespaces).count < 6 || store.isSubmittingAuth || store.lockoutRemainingSeconds > 0)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("用户名")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        TextField("hang", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("密码")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        SecureField("输入登录密码", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                submitCredentials()
                            }
                    }

                    Button {
                        submitCredentials()
                    } label: {
                        HStack(spacing: 8) {
                            if store.isSubmittingAuth {
                                ProgressView().controlSize(.small)
                            }
                            Text(store.isSubmittingAuth ? "登录中…" : "登录")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OCRTheme.accent)
                    .disabled(
                        username.trimmingCharacters(in: .whitespaces).isEmpty ||
                        password.isEmpty ||
                        store.isSubmittingAuth ||
                        store.lockoutRemainingSeconds > 0
                    )

                    Text("令牌仅保存在本机系统钥匙串 · 连续失败 5 次锁定 15 分钟")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(28)
            .frame(maxWidth: 420)
            .background(OCRTheme.cardBackground)
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            .padding(24)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if username.isEmpty {
                username = store.profile.username.isEmpty ? "hang" : store.profile.username
            }
        }
    }

    private func submitCredentials() {
        Task {
            await store.submitLogin(username: username, password: password)
        }
    }

    private func submitTotp(ticket: String) {
        Task {
            await store.submitTotp(ticket: ticket, code: totpCode)
        }
    }

    private func formatCountdown(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%02d:%02d", m, s)
    }
}
