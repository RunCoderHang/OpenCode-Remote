import SwiftUI
import OpenCodeRemoteCore

public struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    private var preferredScheme: ColorScheme? {
        switch store.appearanceMode {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var body: some View {
        Group {
            switch store.route {
            case .setup:
                ServerSetupView()
            case .login:
                LoginView(totpTicket: nil)
            case .totp(let ticket):
                LoginView(totpTicket: ticket)
            case .authenticated:
                if store.biometricLock.isLocked {
                    BiometricUnlockView()
                } else {
                    MainWorkspaceView()
                }
            }
        }
        .tint(OCRTheme.accent)
        .preferredColorScheme(preferredScheme)
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                store.handleAppDidEnterBackground()
            case .active:
                store.handleAppDidBecomeActive()
            default:
                break
            }
        }
        .sheet(
            item: Binding(
                get: { store.activePermissionForSheet },
                set: { _ in }
            )
        ) { request in
            PermissionApprovalSheet(request: request)
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showCommandPalette) {
            CommandPaletteSheet()
                .environmentObject(store)
        }
    }
}
