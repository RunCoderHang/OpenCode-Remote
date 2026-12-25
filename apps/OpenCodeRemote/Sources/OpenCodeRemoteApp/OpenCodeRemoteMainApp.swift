import SwiftUI
import OpenCodeRemoteCore
import OpenCodeRemoteUI
#if os(macOS)
import AppKit
#endif

@main
struct OpenCodeRemoteMainApp: App {
    @StateObject private var store = AppStore()

    init() {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup("OpenCode Remote") {
            RootView()
                .environmentObject(store)
                #if os(macOS)
                .frame(minWidth: 940, idealWidth: 1240, minHeight: 620, idealHeight: 780)
                #endif
        }
        #if os(macOS)
        .commands {
            CommandMenu("会话与视图") {
                Button("命令面板…") {
                    store.showCommandPalette.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(store.route != .authenticated || store.biometricLock.isLocked)

                Button("新建会话") {
                    Task { await store.createNewSession() }
                }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(store.route != .authenticated || store.biometricLock.isLocked)

                Button("中断当前运行") {
                    Task { await store.interruptCurrentSession() }
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(store.route != .authenticated || store.selectedSessionID == nil)

                Divider()

                Button("检查器：文件") {
                    store.showInspector = true
                    store.inspectorTab = .files
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("检查器：Git 改动") {
                    store.showInspector = true
                    store.inspectorTab = .git
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button("检查器：远程终端") {
                    store.showInspector = true
                    store.inspectorTab = .terminal
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button("检查器：会话信息") {
                    store.showInspector = true
                    store.inspectorTab = .info
                }
                .keyboardShortcut("4", modifiers: [.command])
            }
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 580, height: 560)
        }
        #endif
    }
}
