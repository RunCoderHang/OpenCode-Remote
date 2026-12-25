import Foundation
import Combine

public enum AuthRouteState: Equatable {
    case setup
    case login
    case totp(ticket: String)
    case authenticated
}

public enum InspectorTab: String, CaseIterable, Identifiable {
    case files = "files"
    case git = "git"
    case terminal = "terminal"
    case info = "info"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .files: return "文件"
        case .git: return "改动"
        case .terminal: return "终端"
        case .info: return "信息"
        }
    }

    public var systemImage: String {
        switch self {
        case .files: return "folder"
        case .git: return "arrow.triangle.branch"
        case .terminal: return "terminal"
        case .info: return "info.circle"
        }
    }
}

@MainActor
public final class AppStore: ObservableObject {
    // MARK: - Auth, Biometrics & Appearance State
    @Published public var route: AuthRouteState = .setup
    @Published public var profile: ServerProfile
    @Published public var connectionTestResult: ConnectionTestResult?
    @Published public var isTestingConnection = false
    @Published public var isSubmittingAuth = false
    @Published public var authErrorMessage: String?
    @Published public var lockoutRemainingSeconds: Int = 0
    @Published public var biometricUnlockError: String?

    public let biometricLock: BiometricLockState
    @Published public var appearanceMode: AppearanceMode
    @Published public var fontScale: FontScaleOption
    @Published public var showCommandPalette: Bool = false

    // MARK: - Workspaces & Metadata
    @Published public var workspaces: [WorkspaceProject] = []
    @Published public var activeWorkspacePath: String
    @Published public var currentProjectID: String?
    @Published public var worktrees: [WorktreeEntry] = []
    @Published public var serverInfo: OpenCodeServerInfo?
    @Published public var sessionStats: SessionStatsInfo?
    @Published public var mcpServers: [McpServerItem] = []
    @Published public var agents: [AgentInfo] = []
    @Published public var models: [ModelInfo] = []
    @Published public var slashCommands: [SlashCommandInfo] = []
    @Published public var selectedAgentId: String = "build"
    @Published public var selectedModel: ModelRef?

    // MARK: - Sessions & Streaming Chat
    @Published public var sessions: [SessionSummary] = []
    @Published public var remoteSearchedSessions: [SessionSummary]?
    @Published public var sessionSearchQuery: String = ""
    @Published public var selectedSessionID: String?
    @Published public var runningSessionIDs: Set<String> = []
    @Published public var messagesBySession: [String: [ChatMessage]] = [:]
    @Published public var composerText: String = ""
    @Published public var attachedMentionFiles: [String] = []
    @Published public var binaryAttachments: [ComposerBinaryAttachment] = []
    @Published public var atMentionCandidates: [FSEntry] = []
    @Published public var isSendingMessage = false

    // MARK: - SSE Connection State
    @Published public var isSSEConnected = false
    @Published public var isReconnecting = false
    @Published public var reconnectAttempt = 0
    @Published public var lastErrorBanner: String?

    // MARK: - Permissions
    @Published public var pendingPermissions: [PermissionRequestItem] = []
    @Published public var savedPermissions: [SavedPermissionRule] = []

    // MARK: - Inspector: Files, Search, Git, Terminal & Devices
    @Published public var inspectorTab: InspectorTab = .files
    @Published public var showInspector: Bool = true
    @Published public var ignoreCommonBuildDirs: Bool = true
    @Published public var directoryEntriesByPath: [String: [FSEntry]] = [:]
    @Published public var expandedDirectories: Set<String> = []
    @Published public var fileSearchQuery: String = ""
    @Published public var fileSearchResults: [FSEntry] = []
    @Published public var previewFilePath: String?
    @Published public var previewFileContent: String?
    @Published public var previewFileError: String?
    @Published public var isLoadingFilePreview = false

    @Published public var vcsInfo: VcsInfo?
    @Published public var vcsStatusFiles: [VcsFileStatus] = []
    @Published public var vcsDiffs: [FileDiffInfo] = []

    @Published public var terminalRecords: [TerminalExecutionRecord] = []
    @Published public var terminalCommandInput: String = ""
    public let ptyController = PTYSessionController()

    @Published public var devices: [GatewayDevice] = []

    public let credentialStore: CredentialStoring
    public let cacheStore: LocalCacheStore
    public let apiClient: OpenCodeAPIClient
    public let logger: AppLogger

    private var cachedSnapshot: CachedAppSnapshot
    private var sseTask: Task<Void, Never>?
    private var lockoutTimerTask: Task<Void, Never>?
    private var atSearchTask: Task<Void, Never>?
    private var fileSearchTask: Task<Void, Never>?
    private var sessionSearchTask: Task<Void, Never>?
    private var shellMonitorTasks: [String: Task<Void, Never>] = [:]
    private var reasoningStartMs: [String: Double] = [:]
    private var lockObservationCancellable: AnyCancellable?
    private var ptyObservationCancellable: AnyCancellable?

    private static let ignoredFolderNames: Set<String> = [".git", "node_modules", ".build", "DerivedData", ".turbo"]

    public init(
        credentialStore: CredentialStoring = KeychainCredentialStore(),
        cacheStore: LocalCacheStore = LocalCacheStore(),
        apiClient: OpenCodeAPIClient? = nil,
        biometricAuthenticator: BiometricAuthenticating = SystemBiometricAuthenticator(),
        logger: AppLogger = .shared,
        autoConnectSSE: Bool = true
    ) {
        let snap = cacheStore.load()
        self.cachedSnapshot = snap
        self.credentialStore = credentialStore
        self.cacheStore = cacheStore
        self.logger = logger
        self.profile = snap.profile
        self.activeWorkspacePath = snap.selectedWorkspacePath ?? snap.profile.workspaceRoot
        self.ignoreCommonBuildDirs = snap.ignoreCommonBuildDirs
        self.appearanceMode = snap.appearanceMode
        self.fontScale = snap.fontScale
        self.sessions = snap.recentSessions
        self.messagesBySession = snap.cachedMessagesBySession.mapValues { list in
            list.sorted { a, b in
                if a.createdAtMs != b.createdAtMs { return a.createdAtMs < b.createdAtMs }
                return a.id < b.id
            }
        }
        if let defaultAgent = snap.defaultAgentId {
            self.selectedAgentId = defaultAgent
        }
        self.selectedModel = snap.defaultModel

        let hasStoredToken = ((try? credentialStore.loadCredentials()?.accessToken.isEmpty) == false)
        self.biometricLock = BiometricLockState(
            isEnabled: snap.biometricLockEnabled,
            timeoutOption: snap.autoLockTimeout,
            currentlyAuthenticated: hasStoredToken,
            authenticator: biometricAuthenticator
        )
        self.apiClient = apiClient ?? OpenCodeAPIClient(profile: snap.profile, credentialStore: credentialStore)

        // Forward nested BiometricLockState changes to AppStore observers
        self.lockObservationCancellable = self.biometricLock.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        self.ptyObservationCancellable = self.ptyController.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }

        if hasStoredToken {
            self.route = .authenticated
            logger.info("auth", "Restored authenticated session for \(snap.profile.baseURL)")
            if autoConnectSSE {
                PermissionNotificationCenter.shared.configureIfAvailable()
                PermissionNotificationCenter.shared.onActionDecision = { [weak self] sessionID, reqID, decision in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        if let item = self.pendingPermissions.first(where: { $0.id == reqID && $0.sessionID == sessionID }) {
                            await self.respondToPermission(item, decision: decision)
                        }
                    }
                }
                Task { await bootstrapAuthenticatedSession() }
            }
        } else {
            self.route = snap.hasCompletedSetup ? .login : .setup
        }
    }

    deinit {
        sseTask?.cancel()
        lockoutTimerTask?.cancel()
        for (_, task) in shellMonitorTasks { task.cancel() }
    }

    // MARK: - Computed Helpers

    public var selectedSession: SessionSummary? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first(where: { $0.id == id })
    }

    public var currentMessages: [ChatMessage] {
        guard let id = selectedSessionID else { return [] }
        return messagesBySession[id] ?? []
    }

    public var currentSessionTodos: [SessionTodoItem] {
        TodoExtractor.extractLatestTodos(from: currentMessages)
    }

    public var activePermissionForSheet: PermissionRequestItem? {
        guard !biometricLock.isLocked else { return nil }
        if let sel = selectedSessionID,
           let match = pendingPermissions.first(where: { $0.sessionID == sel }) {
            return match
        }
        return pendingPermissions.first
    }

    public func runState(for session: SessionSummary) -> SessionRunState {
        if pendingPermissions.contains(where: { $0.sessionID == session.id }) {
            return .waitingApproval
        }
        if runningSessionIDs.contains(session.id) {
            return .running
        }
        switch session.outcome {
        case "failed": return .failed
        case "interrupted": return .interrupted
        default: return .idle
        }
    }

    public var filteredSessions: [SessionSummary] {
        let q = sessionSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sessions }
        var combined = sessions.filter { s in
            if s.displayTitle.lowercased().contains(q) { return true }
            if let msgs = messagesBySession[s.id] {
                return msgs.contains { $0.plainTextSummary.lowercased().contains(q) }
            }
            return false
        }
        if let remote = remoteSearchedSessions {
            let existingIDs = Set(combined.map(\.id))
            for item in remote where !existingIDs.contains(item.id) {
                combined.append(item)
            }
        }
        return combined
    }

    public var visibleAgents: [AgentInfo] {
        let primary = agents.filter { !$0.hidden && ($0.mode == "primary" || $0.mode == "all") }
        return primary.isEmpty ? agents.filter { !$0.hidden } : primary
    }

    /// Fuzzy-matched `/` slash commands when composer begins with `/` (CHAT-06).
    public var matchingSlashCommands: [SlashCommandInfo] {
        guard composerText.hasPrefix("/") else { return [] }
        let afterSlash = String(composerText.dropFirst())
        guard !afterSlash.contains(" ") && !afterSlash.contains("\n") else { return [] }
        let q = afterSlash.lowercased()
        let pool = slashCommands.isEmpty
            ? [SlashCommandInfo(name: "compact", description: "压缩当前会话历史上下文", isBuiltinCompact: true)]
            : slashCommands
        guard !q.isEmpty else { return pool }
        return pool.filter { cmd in
            cmd.name.lowercased().contains(q) || (cmd.description?.lowercased().contains(q) ?? false)
        }
    }

    /// Extracts active trailing `@query` token in composer for file autocomplete (CHAT-07).
    public var activeAtTokenQuery: String? {
        guard let atIdx = composerText.lastIndex(of: "@") else { return nil }
        if atIdx > composerText.startIndex {
            let prev = composerText[composerText.index(before: atIdx)]
            if !prev.isWhitespace { return nil }
        }
        let suffix = String(composerText[composerText.index(after: atIdx)...])
        if suffix.contains(where: { $0.isWhitespace }) { return nil }
        return suffix
    }

    // MARK: - Biometrics & Appearance Settings (AUTH-05, SET-03)

    public func setBiometricLockEnabled(_ enabled: Bool) {
        biometricLock.isEnabled = enabled
        cachedSnapshot.biometricLockEnabled = enabled
        persistSnapshot()
        logger.info("security", "Biometric lock set to \(enabled)")
    }

    public func setAutoLockTimeout(_ option: AutoLockTimeoutOption) {
        biometricLock.timeoutOption = option
        cachedSnapshot.autoLockTimeout = option
        persistSnapshot()
    }

    public func setAppearanceMode(_ mode: AppearanceMode) {
        appearanceMode = mode
        cachedSnapshot.appearanceMode = mode
        persistSnapshot()
    }

    public func setFontScale(_ scale: FontScaleOption) {
        fontScale = scale
        cachedSnapshot.fontScale = scale
        persistSnapshot()
    }

    public func handleAppDidEnterBackground(now: Date = Date()) {
        biometricLock.recordDidEnterBackground(at: now)
    }

    public func handleAppDidBecomeActive(now: Date = Date()) {
        biometricLock.evaluateLockOnForeground(isAuthenticated: route == .authenticated, now: now)
    }

    public func attemptBiometricUnlock() async {
        biometricUnlockError = nil
        let outcome = await biometricLock.attemptUnlock()
        switch outcome {
        case .unlocked:
            logger.info("security", "Biometric unlock succeeded")
        case .failed(let remaining):
            biometricUnlockError = "解锁失败，还剩 \(remaining) 次尝试机会"
            logger.warn("security", "Biometric unlock failed (remaining=\(remaining))")
        case .fallbackToPasswordRequired:
            logger.warn("security", "Biometric unlock failed 3 times; falling back to password login")
            await performLogout()
            authErrorMessage = "生物识别连续失败 3 次，请使用账号密码重新登录"
        }
    }

    // MARK: - Setup & Login Actions

    public func testServerConnection() async {
        authErrorMessage = nil
        connectionTestResult = nil
        isTestingConnection = true
        defer { isTestingConnection = false }
        await apiClient.updateProfile(profile)
        do {
            let res = try await apiClient.testConnection()
            connectionTestResult = res
            logger.info("network", "Connection test OK (\(res.latencyMs)ms, opencode=\(res.opencodeVersion ?? "?"))")
        } catch {
            authErrorMessage = error.localizedDescription
            logger.error("network", "Connection test failed: \(error.localizedDescription)")
        }
    }

    public func completeSetupAndProceedToLogin() async {
        guard profile.normalizedBaseURL != nil else {
            authErrorMessage = OpenCodeAPIError.invalidServerURL.errorDescription
            return
        }
        await apiClient.updateProfile(profile)
        cachedSnapshot.profile = profile
        cachedSnapshot.hasCompletedSetup = true
        cacheStore.save(cachedSnapshot)
        authErrorMessage = nil
        route = .login
    }

    public func returnToServerSetup() {
        authErrorMessage = nil
        connectionTestResult = nil
        route = .setup
    }

    public func submitLogin(username: String, password: String) async {
        guard lockoutRemainingSeconds == 0 else { return }
        authErrorMessage = nil
        isSubmittingAuth = true
        defer { isSubmittingAuth = false }

        profile.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        await apiClient.updateProfile(profile)
        persistSnapshot()

        do {
            let res = try await apiClient.login(
                username: profile.username,
                password: password,
                deviceId: cachedSnapshot.deviceIdentifier,
                deviceName: Self.currentDeviceName(),
                platform: Self.currentPlatformName()
            )
            if res.totpRequired == true, let ticket = res.ticket {
                route = .totp(ticket: ticket)
                return
            }
            biometricLock.unlockForFreshLogin()
            route = .authenticated
            logger.info("auth", "Login succeeded for user \(profile.username)")
            await bootstrapAuthenticatedSession()
        } catch let err as OpenCodeAPIError {
            handleAuthError(err)
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func submitTotp(ticket: String, code: String) async {
        guard lockoutRemainingSeconds == 0 else { return }
        authErrorMessage = nil
        isSubmittingAuth = true
        defer { isSubmittingAuth = false }

        do {
            _ = try await apiClient.verifyTotp(ticket: ticket, code: code)
            biometricLock.unlockForFreshLogin()
            route = .authenticated
            logger.info("auth", "TOTP verification succeeded")
            await bootstrapAuthenticatedSession()
        } catch let err as OpenCodeAPIError {
            handleAuthError(err)
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func performLogout() async {
        sseTask?.cancel()
        sseTask = nil
        for (_, t) in shellMonitorTasks { t.cancel() }
        shellMonitorTasks.removeAll()
        isSSEConnected = false
        isReconnecting = false
        biometricLock.unlockForFreshLogin()
        await ptyController.disconnect(using: apiClient, directory: activeWorkspacePath)
        await apiClient.logout()
        sessions = []
        messagesBySession = [:]
        pendingPermissions = []
        savedPermissions = []
        mcpServers = []
        worktrees = []
        sessionStats = nil
        binaryAttachments = []
        runningSessionIDs = []
        terminalRecords = []
        devices = []
        cacheStore.clearSessionCache()
        logger.info("auth", "User logged out")
        route = .login
    }

    private func handleAuthError(_ err: OpenCodeAPIError) {
        logger.warn("auth", "Auth error: \(err.localizedDescription)")
        if case .rateLimited(let seconds, let message) = err {
            authErrorMessage = message
            startLockoutCountdown(seconds: seconds)
        } else {
            authErrorMessage = err.errorDescription
        }
    }

    private func startLockoutCountdown(seconds: Int) {
        lockoutTimerTask?.cancel()
        lockoutRemainingSeconds = max(1, seconds)
        lockoutTimerTask = Task { [weak self] in
            while let self = self, self.lockoutRemainingSeconds > 0, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                self.lockoutRemainingSeconds = max(0, self.lockoutRemainingSeconds - 1)
            }
        }
    }

    // MARK: - Authenticated Bootstrap & Workspaces

    public func bootstrapAuthenticatedSession() async {
        await apiClient.updateProfile(profile)
        await loadWorkspaces()
        await refreshActiveWorkspaceData()
        startSSESupervisor()
    }

    public func loadWorkspaces() async {
        let root = profile.workspaceRoot
        do {
            let entries = try await apiClient.listDirectory(directory: root)
            var projects: [WorkspaceProject] = []
            for entry in entries where entry.isDirectory {
                let name = entry.name
                guard !name.hasPrefix(".") else { continue }
                let fullPath = (root as NSString).appendingPathComponent(name)
                let branch = try? await apiClient.fetchVcsInfo(directory: fullPath).displayBranch
                let isPinned = cachedSnapshot.pinnedWorkspaces.contains(fullPath)
                projects.append(WorkspaceProject(name: name, path: fullPath, branch: branch, pinned: isPinned))
            }
            projects.sort { a, b in
                if a.pinned != b.pinned { return a.pinned && !b.pinned }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            // WS-03: cap pinned/recent list display cleanly
            self.workspaces = projects
            if activeWorkspacePath == root, let first = projects.first {
                activeWorkspacePath = first.path
                persistSnapshot()
            }
        } catch {
            handleOperationalError(error)
        }
    }

    public func switchWorkspace(to path: String) async {
        guard path != activeWorkspacePath else { return }
        logger.info("workspace", "Switching workspace to \(path)")
        await ptyController.disconnect(using: apiClient, directory: activeWorkspacePath)
        activeWorkspacePath = path
        selectedSessionID = nil
        directoryEntriesByPath = [:]
        expandedDirectories = []
        fileSearchQuery = ""
        fileSearchResults = []
        worktrees = []
        previewFilePath = nil
        previewFileContent = nil
        persistSnapshot()
        await refreshActiveWorkspaceData()
        startSSESupervisor()
    }

    public func togglePinWorkspace(_ path: String) {
        if let idx = cachedSnapshot.pinnedWorkspaces.firstIndex(of: path) {
            cachedSnapshot.pinnedWorkspaces.remove(at: idx)
        } else {
            cachedSnapshot.pinnedWorkspaces.insert(path, at: 0)
            if cachedSnapshot.pinnedWorkspaces.count > 10 {
                cachedSnapshot.pinnedWorkspaces = Array(cachedSnapshot.pinnedWorkspaces.prefix(10))
            }
        }
        for i in workspaces.indices where workspaces[i].path == path {
            workspaces[i].pinned = cachedSnapshot.pinnedWorkspaces.contains(path)
        }
        persistSnapshot()
    }

    public func refreshActiveWorkspaceData() async {
        let dir = activeWorkspacePath
        async let infoTask = try? apiClient.fetchServerInfo(directory: dir)
        async let agentsTask = try? apiClient.listAgents(directory: dir)
        async let modelsTask = try? apiClient.listModels(directory: dir)
        async let defaultModelTask = try? apiClient.fetchDefaultModel(directory: dir)
        async let commandsTask = try? apiClient.listCommands(directory: dir)
        async let sessionsTask = try? apiClient.listSessions(directory: dir)
        async let activeTask = try? apiClient.fetchActiveSessions(directory: dir)
        async let permsTask = try? apiClient.listPendingPermissions(directory: dir)
        async let savedPermsTask = try? apiClient.listSavedPermissions(directory: dir)
        async let rootFilesTask = try? apiClient.listDirectory(directory: dir)
        async let vcsInfoTask = try? apiClient.fetchVcsInfo(directory: dir)
        async let vcsStatusTask = try? apiClient.fetchVcsStatus(directory: dir)
        async let vcsDiffTask = try? apiClient.fetchVcsDiff(directory: dir)
        async let locationTask = try? apiClient.fetchLocationInfo(directory: dir)
        async let mcpTask = try? apiClient.listMcpServers(directory: dir)
        async let statsTask = try? apiClient.fetchSessionStats(directory: dir)

        if let info = await infoTask { self.serverInfo = info }
        if let loc = await locationTask {
            self.currentProjectID = loc.project.id
            if let wts = try? await apiClient.listWorktrees(directory: dir, projectID: loc.project.id) {
                self.worktrees = wts.filter { $0.directory.hasPrefix(profile.workspaceRoot) }
            }
        }
        if let mcps = await mcpTask { self.mcpServers = mcps }
        if let st = await statsTask { self.sessionStats = st }
        if let fetchedAgents = await agentsTask, !fetchedAgents.isEmpty {
            self.agents = fetchedAgents
            if !fetchedAgents.contains(where: { $0.id == selectedAgentId }),
               let first = visibleAgents.first {
                selectedAgentId = first.id
            }
        }
        if let fetchedModels = await modelsTask {
            self.models = fetchedModels
        }
        if let defModel = await defaultModelTask {
            if selectedModel == nil {
                selectedModel = defModel.asRef
            }
        } else if selectedModel == nil, let firstModel = models.first {
            selectedModel = firstModel.asRef
        }
        if let cmds = await commandsTask {
            self.slashCommands = cmds
        }
        if let activeSet = await activeTask {
            self.runningSessionIDs = activeSet
        }
        if let perms = await permsTask {
            self.pendingPermissions = perms
        }
        if let saved = await savedPermsTask {
            self.savedPermissions = saved
        }
        if let rootEntries = await rootFilesTask {
            self.directoryEntriesByPath[""] = filterEntries(rootEntries)
        }
        if let vi = await vcsInfoTask { self.vcsInfo = vi }
        if let vs = await vcsStatusTask { self.vcsStatusFiles = vs }
        if let vd = await vcsDiffTask { self.vcsDiffs = vd }

        if let fetchedSessions = await sessionsTask {
            self.sessions = fetchedSessions
            if selectedSessionID == nil || !fetchedSessions.contains(where: { $0.id == selectedSessionID }) {
                selectedSessionID = fetchedSessions.first?.id
            }
            persistSnapshot()
            if let sel = selectedSessionID {
                await loadMessages(for: sel)
            }
        }
    }

    // MARK: - Session Search, Export, Fork & Revert (SES-03, SES-04, CHAT-09)

    public func updateSessionSearch(_ query: String) {
        sessionSearchQuery = query
        sessionSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            remoteSearchedSessions = nil
            return
        }
        let dir = activeWorkspacePath
        sessionSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self = self else { return }
            if let results = try? await self.apiClient.listSessions(directory: dir, search: trimmed) {
                self.remoteSearchedSessions = results
            }
        }
    }

    public func exportCurrentSessionMarkdown() -> String? {
        guard let session = selectedSession else { return nil }
        return SessionMarkdownExporter.render(
            session: session,
            messages: currentMessages,
            workspacePath: activeWorkspacePath
        )
    }

    public func selectSession(_ sessionID: String) async {
        selectedSessionID = sessionID
        if let s = selectedSession {
            if let a = s.agent { selectedAgentId = a }
            if let m = s.model { selectedModel = m }
        }
        await loadMessages(for: sessionID)
    }

    public func createNewSession(title: String? = nil, agent: String? = nil, model: ModelRef? = nil) async {
        let dir = activeWorkspacePath
        let chosenAgent = agent ?? selectedAgentId
        let chosenModel = model ?? selectedModel
        do {
            let created = try await apiClient.createSession(
                directory: dir,
                title: title,
                agent: chosenAgent,
                model: chosenModel
            )
            sessions.removeAll { $0.id == created.id }
            sessions.insert(created, at: 0)
            selectedSessionID = created.id
            messagesBySession[created.id] = []
            logger.info("session", "Created session \(created.id)")
            persistSnapshot()
        } catch {
            handleOperationalError(error)
        }
    }

    public func deleteSession(_ sessionID: String) async {
        do {
            try await apiClient.deleteSession(directory: activeWorkspacePath, sessionID: sessionID)
            sessions.removeAll { $0.id == sessionID }
            messagesBySession.removeValue(forKey: sessionID)
            if selectedSessionID == sessionID {
                selectedSessionID = sessions.first?.id
            }
            logger.info("session", "Deleted session \(sessionID)")
            persistSnapshot()
        } catch {
            handleOperationalError(error)
        }
    }

    public func renameSession(_ sessionID: String, newTitle: String) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await apiClient.renameSession(directory: activeWorkspacePath, sessionID: sessionID, title: trimmed)
            if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
                sessions[idx].title = trimmed
                persistSnapshot()
            }
        } catch {
            handleOperationalError(error)
        }
    }

    public func forkFromMessage(_ message: ChatMessage) async {
        guard let sid = selectedSessionID else { return }
        do {
            let forked = try await apiClient.forkSession(
                directory: activeWorkspacePath,
                sessionID: sid,
                beforeMessageID: message.id.hasPrefix("msg_") ? message.id : nil
            )
            sessions.removeAll { $0.id == forked.id }
            sessions.insert(forked, at: 0)
            selectedSessionID = forked.id
            logger.info("session", "Forked session \(sid) -> \(forked.id)")
            await loadMessages(for: forked.id)
        } catch {
            handleOperationalError(error)
        }
    }

    public func revertToMessage(_ message: ChatMessage) async {
        guard let sid = selectedSessionID, message.id.hasPrefix("msg_") else { return }
        do {
            try await apiClient.revertSession(
                directory: activeWorkspacePath,
                sessionID: sid,
                messageID: message.id,
                restoreFiles: true
            )
            logger.info("session", "Reverted session \(sid) to \(message.id)")
            await loadMessages(for: sid)
            await refreshGitChanges()
        } catch {
            handleOperationalError(error)
        }
    }

    public func regenerateFromMessage(_ message: ChatMessage) async {
        guard let sid = selectedSessionID else { return }
        let msgs = messagesBySession[sid] ?? []
        guard let idx = msgs.firstIndex(where: { $0.id == message.id }) else { return }

        // Locate the user message to replay
        let targetUserMsg: ChatMessage? = {
            if message.role == .user { return message }
            return msgs[..<idx].last(where: { $0.role == .user })
        }()
        guard let userMsg = targetUserMsg else { return }
        let promptText = userMsg.plainTextSummary
        guard !promptText.isEmpty else { return }

        if userMsg.id.hasPrefix("msg_") {
            try? await apiClient.revertSession(
                directory: activeWorkspacePath,
                sessionID: sid,
                messageID: userMsg.id,
                restoreFiles: true
            )
            await loadMessages(for: sid)
        }
        await sendPromptText(promptText)
    }

    public func changeActiveAgent(_ agentId: String) async {
        selectedAgentId = agentId
        cachedSnapshot.defaultAgentId = agentId
        persistSnapshot()
        if let sid = selectedSessionID {
            try? await apiClient.switchSessionAgent(directory: activeWorkspacePath, sessionID: sid, agent: agentId)
        }
    }

    public func changeActiveModel(_ modelRef: ModelRef) async {
        selectedModel = modelRef
        cachedSnapshot.defaultModel = modelRef
        persistSnapshot()
        if let sid = selectedSessionID {
            try? await apiClient.switchSessionModel(directory: activeWorkspacePath, sessionID: sid, model: modelRef)
        }
    }

    // MARK: - Composer `/` Commands & `@` File Mentions (CHAT-06, CHAT-07)

    public func handleComposerTextChanged() {
        atSearchTask?.cancel()
        guard let query = activeAtTokenQuery else {
            if !atMentionCandidates.isEmpty { atMentionCandidates = [] }
            return
        }
        let dir = activeWorkspacePath
        atSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self = self else { return }
            let searchText = query.isEmpty ? "src" : query
            if let results = try? await self.apiClient.findFiles(directory: dir, query: searchText, limit: 12) {
                self.atMentionCandidates = results.filter { !$0.isDirectory }
            }
        }
    }

    public func applySlashCommandSelection(_ command: SlashCommandInfo) {
        composerText = "/\(command.name) "
    }

    public func applyFileMentionSelection(_ entry: FSEntry) {
        let rel = entry.cleanPath
        if let atIdx = composerText.lastIndex(of: "@") {
            composerText = String(composerText[..<atIdx]) + "@\(rel) "
        } else {
            composerText += "@\(rel) "
        }
        if !attachedMentionFiles.contains(rel) {
            attachedMentionFiles.append(rel)
        }
        atMentionCandidates = []
    }

    public func removeAttachedMentionFile(_ path: String) {
        attachedMentionFiles.removeAll { $0 == path }
    }

    public func addBinaryAttachment(name: String, mimeType: String, data: Data) throws {
        let item = try ComposerBinaryAttachment(name: name, mimeType: mimeType, data: data)
        binaryAttachments.append(item)
        logger.info("attachment", "Added attachment \(name) (\(data.count) bytes)")
    }

    public func removeBinaryAttachment(_ id: UUID) {
        binaryAttachments.removeAll { $0.id == id }
    }

    // MARK: - Messages & Sending

    public func loadMessages(for sessionID: String) async {
        do {
            let serverMessages = try await apiClient.listMessages(directory: activeWorkspacePath, sessionID: sessionID)
            messagesBySession[sessionID] = mergeServerMessages(serverMessages, for: sessionID)
            persistSnapshot()
        } catch {
            handleOperationalError(error)
        }
    }

    private func mergeServerMessages(_ serverMessages: [ChatMessage], for sessionID: String) -> [ChatMessage] {
        guard let existing = messagesBySession[sessionID], !existing.isEmpty else {
            return serverMessages
        }
        let serverIDs = Set(serverMessages.map(\.id))
        let deliveredUserTexts = Set(
            serverMessages
                .filter { $0.role == .user }
                .map(\.plainTextSummary)
        )

        var merged = serverMessages
        let isRunning = runningSessionIDs.contains(sessionID)

        for localMsg in existing {
            if localMsg.isOptimistic {
                if !deliveredUserTexts.contains(localMsg.plainTextSummary) {
                    merged.append(localMsg)
                }
            } else if isRunning && localMsg.role == .assistant && !serverIDs.contains(localMsg.id) {
                merged.append(localMsg)
            }
        }
        return merged
    }

    public func sendCurrentPrompt() async {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !binaryAttachments.isEmpty else { return }
        await sendPromptText(text)
    }

    public func sendPromptText(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSendEmptyTextWithAttachment = trimmed.isEmpty && !binaryAttachments.isEmpty
        guard !trimmed.isEmpty || canSendEmptyTextWithAttachment else { return }

        if selectedSessionID == nil {
            await createNewSession()
        }
        guard let sessionID = selectedSessionID else { return }

        let promptText = trimmed.isEmpty ? "请查看附件内容" : trimmed

        // Gather `@path` attachments + binary image/file attachments
        var filesToSend = attachedMentionFiles
        let binariesToSend = binaryAttachments
        for token in promptText.split(whereSeparator: { $0.isWhitespace }) where token.hasPrefix("@") && token.count > 1 {
            let candidate = String(token.dropFirst())
            if candidate.contains("/") || candidate.contains("."), !filesToSend.contains(candidate) {
                filesToSend.append(candidate)
            }
        }

        if composerText.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
            composerText = ""
            attachedMentionFiles = []
            binaryAttachments = []
            atMentionCandidates = []
        }

        // Check if input is a registered `/` slash command (CHAT-06)
        if trimmed.hasPrefix("/") {
            let body = String(trimmed.dropFirst())
            let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            let cmdName = parts.first.map(String.init) ?? ""
            let cmdArgs = parts.count > 1 ? String(parts[1]) : ""

            if cmdName == "compact" {
                isSendingMessage = true
                defer { isSendingMessage = false }
                do {
                    try await apiClient.compactSession(directory: activeWorkspacePath, sessionID: sessionID)
                    appendSystemNotice(to: sessionID, text: "已请求压缩当前会话上下文", isError: false)
                    logger.info("command", "Triggered /compact on \(sessionID)")
                    return
                } catch {
                    handleOperationalError(error)
                    return
                }
            } else if slashCommands.contains(where: { $0.name == cmdName }) {
                runningSessionIDs.insert(sessionID)
                isSendingMessage = true
                defer { isSendingMessage = false }
                do {
                    appendSystemNotice(to: sessionID, text: "执行命令 /\(cmdName) \(cmdArgs)", isError: false)
                    try await apiClient.runSlashCommand(
                        directory: activeWorkspacePath,
                        sessionID: sessionID,
                        name: cmdName,
                        argumentsText: cmdArgs
                    )
                    logger.info("command", "Executed /\(cmdName) on \(sessionID)")
                    return
                } catch {
                    runningSessionIDs.remove(sessionID)
                    handleOperationalError(error)
                    return
                }
            }
        }

        let optimisticID = "optimistic-\(UUID().uuidString)"
        let nowMs = Date().timeIntervalSince1970 * 1000
        let bubbleText: String = {
            guard !binariesToSend.isEmpty else { return promptText }
            let labels = binariesToSend.map { "📎 \($0.name)" }.joined(separator: " ")
            return "\(promptText)\n\(labels)"
        }()
        let optimisticMsg = ChatMessage(
            id: optimisticID,
            role: .user,
            createdAtMs: nowMs,
            parts: [.text(ordinal: 0, text: bubbleText)],
            isOptimistic: true
        )
        var list = messagesBySession[sessionID] ?? []
        list.append(optimisticMsg)
        messagesBySession[sessionID] = list
        runningSessionIDs.insert(sessionID)
        isSendingMessage = true
        defer { isSendingMessage = false }

        do {
            try await apiClient.sendPrompt(
                directory: activeWorkspacePath,
                sessionID: sessionID,
                text: promptText,
                attachedRelativeFiles: filesToSend,
                binaryAttachments: binariesToSend
            )
            logger.info("chat", "Sent prompt to \(sessionID) (files=\(filesToSend.count), binary=\(binariesToSend.count))")
        } catch {
            messagesBySession[sessionID]?.removeAll { $0.id == optimisticID }
            runningSessionIDs.remove(sessionID)
            composerText = trimmed
            handleOperationalError(error)
        }
    }

    public func interruptCurrentSession() async {
        guard let sessionID = selectedSessionID else { return }
        do {
            _ = try await apiClient.interruptSession(directory: activeWorkspacePath, sessionID: sessionID)
            runningSessionIDs.remove(sessionID)
            if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
                sessions[idx].outcome = "interrupted"
            }
            appendSystemNotice(to: sessionID, text: "已中断", isError: false)
            logger.info("session", "Interrupted session \(sessionID)")
        } catch {
            handleOperationalError(error)
        }
    }

    // MARK: - Permissions (PERM-01..04)

    public func respondToPermission(_ item: PermissionRequestItem, decision: PermissionDecision) async {
        do {
            try await apiClient.replyPermission(
                directory: activeWorkspacePath,
                sessionID: item.sessionID,
                requestID: item.id,
                decision: decision
            )
            pendingPermissions.removeAll { $0.id == item.id }
            logger.info("permission", "Replied \(decision.rawValue) to \(item.id)")
            if decision == .always {
                await loadSavedPermissions()
            }
        } catch {
            handleOperationalError(error)
        }
    }

    public func loadSavedPermissions() async {
        if let list = try? await apiClient.listSavedPermissions(directory: activeWorkspacePath) {
            savedPermissions = list
        }
    }

    public func removeSavedPermission(_ rule: SavedPermissionRule) async {
        do {
            try await apiClient.deleteSavedPermission(directory: activeWorkspacePath, id: rule.id)
            savedPermissions.removeAll { $0.id == rule.id }
        } catch {
            handleOperationalError(error)
        }
    }

    // MARK: - Files, Fuzzy Search & Git (FILE-01..03, VCS)

    public func updateFileSearchQuery(_ query: String) {
        fileSearchQuery = query
        fileSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            fileSearchResults = []
            return
        }
        let dir = activeWorkspacePath
        fileSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self = self else { return }
            if let found = try? await self.apiClient.findFiles(directory: dir, query: trimmed, limit: 35) {
                self.fileSearchResults = found
            }
        }
    }

    public func toggleDirectory(_ relativePath: String) async {
        if expandedDirectories.contains(relativePath) {
            expandedDirectories.remove(relativePath)
            return
        }
        expandedDirectories.insert(relativePath)
        if directoryEntriesByPath[relativePath] == nil {
            do {
                let entries = try await apiClient.listDirectory(directory: activeWorkspacePath, subpath: relativePath)
                directoryEntriesByPath[relativePath] = filterEntries(entries)
            } catch {
                handleOperationalError(error)
            }
        }
    }

    public func openFilePreview(_ relativePath: String) async {
        previewFilePath = relativePath
        previewFileContent = nil
        previewFileError = nil
        isLoadingFilePreview = true
        defer { isLoadingFilePreview = false }
        do {
            previewFileContent = try await apiClient.readFileText(directory: activeWorkspacePath, relativePath: relativePath)
        } catch {
            previewFileError = error.localizedDescription
        }
    }

    public func refreshGitChanges() async {
        let dir = activeWorkspacePath
        if let vi = try? await apiClient.fetchVcsInfo(directory: dir) { vcsInfo = vi }
        if let vs = try? await apiClient.fetchVcsStatus(directory: dir) { vcsStatusFiles = vs }
        if let vd = try? await apiClient.fetchVcsDiff(directory: dir) { vcsDiffs = vd }
    }

    // MARK: - Remote Shell Terminal (TERM-01)

    public func executeTerminalCommand(_ rawCommand: String? = nil) async {
        let cmd = (rawCommand ?? terminalCommandInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        if rawCommand == nil {
            terminalCommandInput = ""
        }
        let dir = activeWorkspacePath
        do {
            let proc = try await apiClient.startShellCommand(directory: dir, command: cmd)
            let rec = TerminalExecutionRecord(
                id: proc.id,
                command: cmd,
                cwd: proc.cwd,
                output: "",
                isRunning: proc.isRunning,
                exitCode: proc.exit
            )
            terminalRecords.append(rec)
            logger.info("terminal", "Started shell \(proc.id): \(cmd)")
            monitorShellProcess(id: proc.id, directory: dir)
        } catch {
            handleOperationalError(error)
        }
    }

    public func interruptTerminalCommand(_ id: String) async {
        shellMonitorTasks[id]?.cancel()
        shellMonitorTasks.removeValue(forKey: id)
        do {
            try await apiClient.terminateShellProcess(directory: activeWorkspacePath, id: id)
            if let idx = terminalRecords.firstIndex(where: { $0.id == id }) {
                terminalRecords[idx].isRunning = false
                terminalRecords[idx].output += "\n[已中断]"
            }
            logger.info("terminal", "Terminated shell \(id)")
        } catch {
            handleOperationalError(error)
        }
    }

    private func monitorShellProcess(id: String, directory: String) {
        shellMonitorTasks[id]?.cancel()
        shellMonitorTasks[id] = Task { [weak self] in
            var cursor = 0
            while let self = self, !Task.isCancelled {
                do {
                    let page = try await self.apiClient.readShellOutput(directory: directory, id: id, cursor: cursor)
                    if !page.output.isEmpty, let idx = self.terminalRecords.firstIndex(where: { $0.id == id }) {
                        self.terminalRecords[idx].output += page.output
                    }
                    cursor = page.cursor

                    let info = try await self.apiClient.getShellProcess(directory: directory, id: id)
                    if !info.isRunning {
                        // Drain remaining output bytes once after exit
                        if let finalPage = try? await self.apiClient.readShellOutput(directory: directory, id: id, cursor: cursor),
                           !finalPage.output.isEmpty,
                           let idx = self.terminalRecords.firstIndex(where: { $0.id == id }) {
                            self.terminalRecords[idx].output += finalPage.output
                        }
                        if let idx = self.terminalRecords.firstIndex(where: { $0.id == id }) {
                            self.terminalRecords[idx].isRunning = false
                            self.terminalRecords[idx].exitCode = info.exit
                        }
                        break
                    }
                } catch {
                    if let idx = self.terminalRecords.firstIndex(where: { $0.id == id }) {
                        self.terminalRecords[idx].isRunning = false
                    }
                    break
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            self?.shellMonitorTasks.removeValue(forKey: id)
        }
    }

    public func loadDevices() async {
        if let list = try? await apiClient.listDevices() {
            devices = list
        }
    }

    public func revokeRemoteDevice(_ device: GatewayDevice) async {
        do {
            try await apiClient.revokeDevice(id: device.id)
            if device.current {
                await performLogout()
            } else {
                devices.removeAll { $0.id == device.id }
            }
        } catch {
            handleOperationalError(error)
        }
    }

    // MARK: - M3 Actions: Password Change, Worktrees, Stats, MCP & Interactive PTY

    public func changeAccountPassword(currentPassword: String, newPassword: String) async throws {
        try await apiClient.changePassword(currentPassword: currentPassword, newPassword: newPassword)
        logger.info("auth", "Changed account password and revoked other devices")
        await loadDevices()
    }

    public func rescanWorktrees() async {
        guard let pid = currentProjectID else { return }
        do {
            try await apiClient.refreshWorktrees(directory: activeWorkspacePath, projectID: pid)
            let wts = try await apiClient.listWorktrees(directory: activeWorkspacePath, projectID: pid)
            worktrees = wts.filter { $0.directory.hasPrefix(profile.workspaceRoot) }
        } catch {
            handleOperationalError(error)
        }
    }

    public func loadSessionStats() async {
        if let st = try? await apiClient.fetchSessionStats(directory: activeWorkspacePath) {
            sessionStats = st
        }
    }

    public func loadMcpServers() async {
        if let list = try? await apiClient.listMcpServers(directory: activeWorkspacePath) {
            mcpServers = list
        }
    }

    public func toggleMcpServer(_ item: McpServerItem) async {
        do {
            if item.isConnected {
                try await apiClient.disconnectMcpServer(directory: activeWorkspacePath, name: item.name)
            } else {
                try await apiClient.connectMcpServer(directory: activeWorkspacePath, name: item.name)
            }
            await loadMcpServers()
        } catch {
            handleOperationalError(error)
        }
    }

    public func connectInteractivePTY() async {
        await ptyController.connect(using: apiClient, directory: activeWorkspacePath)
    }

    public func disconnectInteractivePTY() async {
        await ptyController.disconnect(using: apiClient, directory: activeWorkspacePath)
    }

    private func filterEntries(_ entries: [FSEntry]) -> [FSEntry] {
        let filtered = entries.filter { entry in
            guard ignoreCommonBuildDirs else { return true }
            return !Self.ignoredFolderNames.contains(entry.name)
        }
        return filtered.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - SSE Supervisor & Incremental Event Reducer

    public func startSSESupervisor() {
        sseTask?.cancel()
        guard route == .authenticated else { return }
        let directory = activeWorkspacePath

        sseTask = Task { [weak self] in
            var parser = SSEFrameParser()
            var attempt = 0

            while let self = self, !Task.isCancelled, self.route == .authenticated {
                do {
                    let (req, urlSession) = try await self.apiClient.makeEventStreamRequest(
                        directory: directory,
                        lastEventId: parser.lastEventId
                    )
                    let (asyncBytes, response) = try await urlSession.bytes(for: req)
                    if let http = response as? HTTPURLResponse {
                        if http.statusCode == 401 && self.profile.mode == .gateway {
                            try await self.apiClient.forceRefreshTokensIfPossible()
                            continue
                        }
                        guard (200..<300).contains(http.statusCode) else {
                            throw OpenCodeAPIError.httpError(statusCode: http.statusCode, message: "SSE HTTP \(http.statusCode)")
                        }
                    }

                    let wasReconnecting = attempt > 0
                    attempt = 0
                    self.isSSEConnected = true
                    self.isReconnecting = false
                    self.reconnectAttempt = 0
                    self.logger.info("sse", "SSE stream connected (\(directory))")
                    if wasReconnecting {
                        await self.refreshActiveWorkspaceData()
                    }

                    var lineAcc = SSEByteLineAccumulator()
                    for try await byte in asyncBytes {
                        if Task.isCancelled { break }
                        if let line = lineAcc.append(byte),
                           let frame = parser.feedLine(line),
                           let evt = SSEFrameParser.decodeServerEvent(from: frame) {
                            self.applyServerEvent(evt)
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    if case OpenCodeAPIError.unauthorized = error {
                        await self.performLogout()
                        break
                    }
                }

                if Task.isCancelled || self.route != .authenticated { break }
                self.isSSEConnected = false
                self.isReconnecting = true
                attempt += 1
                self.reconnectAttempt = attempt
                let delaySec = min(30, Int(pow(2.0, Double(min(attempt - 1, 5)))))
                self.logger.warn("sse", "SSE disconnected; reconnecting in \(delaySec)s (attempt \(attempt))")
                try? await Task.sleep(nanoseconds: UInt64(delaySec) * 1_000_000_000)
            }
        }
    }

    public func applyServerEvent(_ event: OpenCodeServerEvent) {
        let data = event.data
        switch event.type {
        case "server.connected":
            isSSEConnected = true
            isReconnecting = false

        case "session.created":
            Task { await refreshSessionsListQuietly() }

        case "session.renamed":
            if let sid = event.sessionID,
               let title = data["title"]?.stringValue,
               let idx = sessions.firstIndex(where: { $0.id == sid }) {
                sessions[idx].title = title
            }

        case "session.deleted":
            if let sid = event.sessionID {
                sessions.removeAll { $0.id == sid }
                messagesBySession.removeValue(forKey: sid)
            }

        case "session.execution.started":
            if let sid = event.sessionID {
                runningSessionIDs.insert(sid)
            }

        case "session.execution.succeeded":
            if let sid = event.sessionID {
                runningSessionIDs.remove(sid)
                if let idx = sessions.firstIndex(where: { $0.id == sid }) {
                    sessions[idx].outcome = "succeeded"
                }
                Task {
                    await loadMessages(for: sid)
                    await refreshSessionsListQuietly()
                    await refreshGitChanges()
                }
            }

        case "session.execution.failed":
            if let sid = event.sessionID {
                runningSessionIDs.remove(sid)
                if let idx = sessions.firstIndex(where: { $0.id == sid }) {
                    sessions[idx].outcome = "failed"
                }
                let errText = WireMessageDecoder.extractErrorText(data["error"]) ?? "执行出错"
                appendSystemNotice(to: sid, text: errText, isError: true)
                Task { await loadMessages(for: sid) }
            }

        case "session.execution.interrupted":
            if let sid = event.sessionID {
                runningSessionIDs.remove(sid)
                if let idx = sessions.firstIndex(where: { $0.id == sid }) {
                    sessions[idx].outcome = "interrupted"
                }
                Task { await loadMessages(for: sid) }
            }

        case "session.inbox.delivered":
            if let sid = event.sessionID, sid == selectedSessionID {
                Task { await loadMessages(for: sid) }
            }

        case "session.step.started":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue else { break }
            runningSessionIDs.insert(sid)
            ensureAssistantMessage(
                sessionID: sid,
                messageID: msgID,
                agent: data["agent"]?.stringValue,
                model: WireMessageDecoder.decodeModelRef(data["model"])
            )

        case "session.text.started":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue else { break }
            upsertTextPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: nil, fullText: "")

        case "session.text.delta":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue,
                  let delta = data["delta"]?.stringValue else { break }
            upsertTextPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: delta, fullText: nil)

        case "session.text.ended":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue,
                  let full = data["text"]?.stringValue else { break }
            upsertTextPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: nil, fullText: full)

        case "session.reasoning.started":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue else { break }
            reasoningStartMs["\(msgID)-\(ord)"] = Date().timeIntervalSince1970 * 1000
            upsertReasoningPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: nil, fullText: "", duration: nil)

        case "session.reasoning.delta":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue,
                  let delta = data["delta"]?.stringValue else { break }
            upsertReasoningPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: delta, fullText: nil, duration: nil)

        case "session.reasoning.ended":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let ord = data["ordinal"]?.intValue,
                  let full = data["text"]?.stringValue else { break }
            var dur: Int? = nil
            if let started = reasoningStartMs.removeValue(forKey: "\(msgID)-\(ord)") {
                dur = max(1, Int(round((Date().timeIntervalSince1970 * 1000 - started) / 1000.0)))
            }
            upsertReasoningPart(sessionID: sid, messageID: msgID, ordinal: ord, delta: nil, fullText: full, duration: dur)

        case "session.tool.input.started":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let toolID = data["id"]?.stringValue,
                  let name = data["name"]?.stringValue else { break }
            upsertToolPart(sessionID: sid, messageID: msgID, toolID: toolID) { tc in
                tc.name = name
                tc.status = .streaming
                tc.createdAtMs = Date().timeIntervalSince1970 * 1000
            }

        case "session.tool.input.delta":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let toolID = data["id"]?.stringValue,
                  let delta = data["delta"]?.stringValue else { break }
            upsertToolPart(sessionID: sid, messageID: msgID, toolID: toolID) { tc in
                tc.rawStreamingInput += delta
            }

        case "session.tool.called":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let toolID = data["id"]?.stringValue else { break }
            let inputObj = data["input"]?.objectValue ?? [:]
            upsertToolPart(sessionID: sid, messageID: msgID, toolID: toolID) { tc in
                tc.status = .running
                if !inputObj.isEmpty { tc.inputObject = inputObj }
            }

        case "session.tool.success":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let toolID = data["id"]?.stringValue else { break }
            let output = WireMessageDecoder.extractToolContent(data["content"])
            upsertToolPart(sessionID: sid, messageID: msgID, toolID: toolID) { tc in
                tc.status = .completed
                tc.outputText = output
                tc.completedAtMs = Date().timeIntervalSince1970 * 1000
            }

        case "session.tool.failed":
            guard let sid = event.sessionID,
                  let msgID = data["assistantMessageID"]?.stringValue,
                  let toolID = data["id"]?.stringValue else { break }
            let err = WireMessageDecoder.extractErrorText(data["error"]) ?? "工具执行失败"
            upsertToolPart(sessionID: sid, messageID: msgID, toolID: toolID) { tc in
                tc.status = .error
                tc.errorMessage = err
                tc.completedAtMs = Date().timeIntervalSince1970 * 1000
            }

        case "permission.asked":
            if let id = data["id"]?.stringValue,
               let sid = data["sessionID"]?.stringValue,
               let action = data["action"]?.stringValue {
                let resources = data["resources"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let save = data["save"]?.arrayValue?.compactMap(\.stringValue)
                let msg = data["message"]?.stringValue
                let meta = data["metadata"]?.objectValue
                let item = PermissionRequestItem(
                    id: id,
                    sessionID: sid,
                    action: action,
                    resources: resources,
                    save: save,
                    message: msg,
                    metadata: meta
                )
                if !pendingPermissions.contains(where: { $0.id == id }) {
                    pendingPermissions.append(item)
                    let risk = RiskClassifier.assess(request: item)
                    logger.warn("permission", "Permission asked (\(item.action), risk=\(risk.level.rawValue))")
                    PermissionNotificationCenter.shared.notifyPermissionAsked(item, isHighRisk: risk.level == .high)
                }
            }

        case "permission.replied":
            if let reqID = data["requestID"]?.stringValue {
                pendingPermissions.removeAll { $0.id == reqID }
            }

        case "shell.exited":
            if let id = data["id"]?.stringValue,
               let idx = terminalRecords.firstIndex(where: { $0.id == id }) {
                terminalRecords[idx].isRunning = false
                if let code = data["exit"]?.intValue {
                    terminalRecords[idx].exitCode = code
                }
            }

        default:
            break
        }
    }

    // MARK: - Live Message Part Mutators

    private func ensureAssistantMessage(sessionID: String, messageID: String, agent: String?, model: ModelRef?) {
        var list = messagesBySession[sessionID] ?? []
        if let idx = list.firstIndex(where: { $0.id == messageID }) {
            if let agent = agent { list[idx].agent = agent }
            if let model = model { list[idx].model = model }
        } else {
            list.append(
                ChatMessage(
                    id: messageID,
                    role: .assistant,
                    createdAtMs: Date().timeIntervalSince1970 * 1000,
                    agent: agent ?? selectedAgentId,
                    model: model ?? selectedModel
                )
            )
        }
        messagesBySession[sessionID] = list
    }

    private func upsertTextPart(sessionID: String, messageID: String, ordinal: Int, delta: String?, fullText: String?) {
        ensureAssistantMessage(sessionID: sessionID, messageID: messageID, agent: nil, model: nil)
        guard var list = messagesBySession[sessionID],
              let mIdx = list.firstIndex(where: { $0.id == messageID }) else { return }

        if let pIdx = list[mIdx].parts.firstIndex(where: {
            if case .text(let ord, _) = $0 { return ord == ordinal }
            return false
        }) {
            if case .text(_, let existing) = list[mIdx].parts[pIdx] {
                let updated = fullText ?? (existing + (delta ?? ""))
                list[mIdx].parts[pIdx] = .text(ordinal: ordinal, text: updated)
            }
        } else {
            list[mIdx].parts.append(.text(ordinal: ordinal, text: fullText ?? delta ?? ""))
        }
        messagesBySession[sessionID] = list
    }

    private func upsertReasoningPart(
        sessionID: String,
        messageID: String,
        ordinal: Int,
        delta: String?,
        fullText: String?,
        duration: Int?
    ) {
        ensureAssistantMessage(sessionID: sessionID, messageID: messageID, agent: nil, model: nil)
        guard var list = messagesBySession[sessionID],
              let mIdx = list.firstIndex(where: { $0.id == messageID }) else { return }

        if let pIdx = list[mIdx].parts.firstIndex(where: {
            if case .reasoning(let ord, _, _) = $0 { return ord == ordinal }
            return false
        }) {
            if case .reasoning(_, let existing, let prevDur) = list[mIdx].parts[pIdx] {
                let updated = fullText ?? (existing + (delta ?? ""))
                list[mIdx].parts[pIdx] = .reasoning(ordinal: ordinal, text: updated, durationSeconds: duration ?? prevDur)
            }
        } else {
            list[mIdx].parts.append(.reasoning(ordinal: ordinal, text: fullText ?? delta ?? "", durationSeconds: duration))
        }
        messagesBySession[sessionID] = list
    }

    private func upsertToolPart(
        sessionID: String,
        messageID: String,
        toolID: String,
        mutate: (inout ChatToolCall) -> Void
    ) {
        ensureAssistantMessage(sessionID: sessionID, messageID: messageID, agent: nil, model: nil)
        guard var list = messagesBySession[sessionID],
              let mIdx = list.firstIndex(where: { $0.id == messageID }) else { return }

        if let pIdx = list[mIdx].parts.firstIndex(where: {
            if case .tool(let tc) = $0 { return tc.id == toolID }
            return false
        }) {
            if case .tool(var tc) = list[mIdx].parts[pIdx] {
                mutate(&tc)
                list[mIdx].parts[pIdx] = .tool(tc)
            }
        } else {
            var tc = ChatToolCall(id: toolID, name: "tool")
            mutate(&tc)
            list[mIdx].parts.append(.tool(tc))
        }
        messagesBySession[sessionID] = list
    }

    private func appendSystemNotice(to sessionID: String, text: String, isError: Bool) {
        var list = messagesBySession[sessionID] ?? []
        list.append(
            ChatMessage(
                id: "sys-\(UUID().uuidString)",
                role: .system,
                createdAtMs: Date().timeIntervalSince1970 * 1000,
                parts: isError ? [] : [.text(ordinal: 0, text: text)],
                errorText: isError ? text : nil
            )
        )
        messagesBySession[sessionID] = list
    }

    private func refreshSessionsListQuietly() async {
        if let fetched = try? await apiClient.listSessions(directory: activeWorkspacePath) {
            sessions = fetched
            persistSnapshot()
        }
    }

    private func persistSnapshot() {
        cachedSnapshot.profile = profile
        cachedSnapshot.selectedWorkspacePath = activeWorkspacePath
        cachedSnapshot.ignoreCommonBuildDirs = ignoreCommonBuildDirs
        cachedSnapshot.biometricLockEnabled = biometricLock.isEnabled
        cachedSnapshot.autoLockTimeout = biometricLock.timeoutOption
        cachedSnapshot.appearanceMode = appearanceMode
        cachedSnapshot.fontScale = fontScale
        cachedSnapshot.recentSessions = sessions
        cachedSnapshot.cachedMessagesBySession = messagesBySession
        cacheStore.save(cachedSnapshot)
    }

    private func handleOperationalError(_ error: Error) {
        logger.error("app", error.localizedDescription)
        if case OpenCodeAPIError.unauthorized = error {
            Task { await performLogout() }
            return
        }
        lastErrorBanner = error.localizedDescription
    }

    private static func currentDeviceName() -> String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return "iPhone"
        #endif
    }

    private static func currentPlatformName() -> String {
        #if os(macOS)
        return "macOS"
        #else
        return "iOS"
        #endif
    }
}
