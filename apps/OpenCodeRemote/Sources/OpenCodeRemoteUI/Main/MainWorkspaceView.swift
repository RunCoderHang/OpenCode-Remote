import SwiftUI
import OpenCodeRemoteCore

public struct MainWorkspaceView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showNewSessionSheet = false
    @State private var showSettingsModal = false

    public init() {}

    public var body: some View {
        #if os(macOS)
        macOSLayout
            .sheet(isPresented: $showNewSessionSheet) {
                NewSessionSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showSettingsModal) {
                NavigationStack {
                    SettingsView()
                        .environmentObject(store)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { showSettingsModal = false }
                            }
                        }
                }
                .frame(minWidth: 560, minHeight: 520)
            }
        #else
        iOSLayout
            .sheet(isPresented: $showNewSessionSheet) {
                NewSessionSheet()
                    .environmentObject(store)
            }
        #endif
    }

    #if os(macOS)
    private var macOSLayout: some View {
        NavigationSplitView {
            SidebarView(
                onNewSession: { showNewSessionSheet = true },
                onOpenSettings: { showSettingsModal = true }
            )
            .navigationSplitViewColumnWidth(min: 230, ideal: 265, max: 340)
        } detail: {
            HStack(spacing: 0) {
                ChatDetailView(onNewSession: { showNewSessionSheet = true })
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                if store.showInspector {
                    Divider()
                    InspectorPaneView()
                        .frame(width: 340)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        store.showCommandPalette = true
                    } label: {
                        Label("命令面板", systemImage: "command")
                    }
                    .help("打开命令面板 (⌘K)")

                    Button {
                        showNewSessionSheet = true
                    } label: {
                        Label("新建会话", systemImage: "square.and.pencil")
                    }
                    .help("新建会话 (⌘N)")

                    Button {
                        Task { await store.refreshActiveWorkspaceData() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .help("刷新当前工作区与会话")

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            store.showInspector.toggle()
                        }
                    } label: {
                        Label("检查器", systemImage: "sidebar.right")
                    }
                    .help("显示/隐藏右侧检查器")
                }
            }
        }
    }
    #endif

    #if !os(macOS)
    private var iOSLayout: some View {
        TabView {
            NavigationStack {
                SidebarView(
                    onNewSession: { showNewSessionSheet = true },
                    onOpenSettings: {}
                )
                .navigationTitle("会话")
                .navigationDestination(for: String.self) { sessionID in
                    ChatDetailView(onNewSession: { showNewSessionSheet = true })
                        .onAppear {
                            if store.selectedSessionID != sessionID {
                                Task { await store.selectSession(sessionID) }
                            }
                        }
                }
            }
            .tabItem {
                Label("会话", systemImage: "bubble.left.and.bubble.right")
            }

            NavigationStack {
                FileBrowserView()
                    .navigationTitle("文件")
            }
            .tabItem {
                Label("文件", systemImage: "folder")
            }

            NavigationStack {
                GitChangesView()
                    .navigationTitle("改动")
            }
            .tabItem {
                Label("改动", systemImage: "arrow.triangle.branch")
            }

            NavigationStack {
                TerminalPaneView()
                    .navigationTitle("终端")
            }
            .tabItem {
                Label("终端", systemImage: "terminal")
            }

            NavigationStack {
                SettingsView()
                    .navigationTitle("设置")
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
        }
    }
    #endif
}
