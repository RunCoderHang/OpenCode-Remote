import SwiftUI
import OpenCodeRemoteCore

public struct BiometricUnlockView: View {
    @EnvironmentObject private var store: AppStore

    public init() {}

    public var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(OCRTheme.accentLight, lineWidth: 2.5)
                        .frame(width: 84, height: 84)
                    Image(systemName: iconName)
                        .font(.system(size: 38, weight: .light))
                        .foregroundColor(OCRTheme.accentLight)
                }

                Text("OpenCode Remote 已锁定")
                    .font(.title3.bold())

                Text("使用 \(store.biometricLock.biometryName) 解锁以继续访问 \(store.profile.baseURL)")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)

                if let err = store.biometricUnlockError {
                    Text(err)
                        .font(.caption.weight(.medium))
                        .foregroundColor(OCRTheme.danger)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(OCRTheme.danger.opacity(0.12))
                        .cornerRadius(8)
                }

                Button {
                    Task { await store.attemptBiometricUnlock() }
                } label: {
                    HStack(spacing: 8) {
                        if store.biometricLock.isAuthenticating {
                            ProgressView().controlSize(.small)
                        }
                        Text("使用 \(store.biometricLock.biometryName) 解锁")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(OCRTheme.accent)
                .disabled(store.biometricLock.isAuthenticating)

                Button("改用账号密码登录") {
                    Task { await store.performLogout() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(30)
            .frame(maxWidth: 390)
            .background(OCRTheme.cardBackground)
            .cornerRadius(16)
            .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
            .padding(24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var iconName: String {
        #if os(macOS)
        return "touchid"
        #else
        return "faceid"
        #endif
    }
}
