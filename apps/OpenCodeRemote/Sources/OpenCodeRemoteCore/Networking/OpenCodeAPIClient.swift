import Foundation

public enum OpenCodeAPIError: Error, LocalizedError, Equatable {
    case invalidServerURL
    case unauthorized(message: String, remainingAttempts: Int?)
    case rateLimited(retryAfterSeconds: Int, message: String)
    case forbidden(message: String)
    case fileTooLarge(maxBytes: Int)
    case httpError(statusCode: Int, message: String)
    case networkError(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "服务器地址格式无效，请输入形如 http://127.0.0.1:8080 或 https://域名 的地址"
        case .unauthorized(let message, let remaining):
            if let rem = remaining {
                return "\(message)（剩余 \(rem) 次尝试）"
            }
            return message
        case .rateLimited(let sec, let message):
            return "\(message)（\(sec)s）"
        case .forbidden(let message):
            return message
        case .fileTooLarge(let maxBytes):
            return "文件超过 \(maxBytes / (1024 * 1024)) MB 预览上限"
        case .httpError(let code, let message):
            return "请求失败 (HTTP \(code))：\(message)"
        case .networkError(let detail):
            return "网络连接异常：\(detail)"
        case .decodingError(let detail):
            return "数据解析失败：\(detail)"
        }
    }
}

public actor OpenCodeAPIClient {
    private var profile: ServerProfile
    private let credentialStore: CredentialStoring
    private let session: URLSession
    private var refreshTask: Task<StoredCredentials, Error>?

    public init(
        profile: ServerProfile,
        credentialStore: CredentialStoring,
        session: URLSession? = nil
    ) {
        self.profile = profile
        self.credentialStore = credentialStore
        if let session = session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 30
            cfg.timeoutIntervalForResource = 3600
            self.session = URLSession(configuration: cfg)
        }
    }

    public func updateProfile(_ newProfile: ServerProfile) {
        self.profile = newProfile
    }

    public func currentProfile() -> ServerProfile {
        profile
    }

    // MARK: - Health & Auth

    public func testConnection() async throws -> ConnectionTestResult {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }
        let start = Date()
        switch profile.mode {
        case .gateway:
            let url = base.appendingPathComponent("auth/health")
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            let (data, res) = try await performRaw(req)
            let latency = max(1, Int(round(Date().timeIntervalSince(start) * 1000)))
            guard (200..<300).contains(res.statusCode) else {
                throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
            }
            let health = try decode(GatewayHealthResponse.self, from: data)
            return ConnectionTestResult(
                latencyMs: latency,
                gatewayVersion: health.version,
                opencodeVersion: health.opencode.version,
                opencodeUp: health.opencode.up
            )

        case .direct:
            let url = base.appendingPathComponent("api/info")
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            if let creds = try? credentialStore.loadCredentials(), let pw = creds.basicPassword {
                let raw = "\(profile.username.isEmpty ? "opencode" : profile.username):\(pw)"
                req.setValue("Basic \(Data(raw.utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
            }
            let (data, res) = try await performRaw(req)
            let latency = max(1, Int(round(Date().timeIntervalSince(start) * 1000)))
            if res.statusCode == 401 {
                // Server is reachable and challenging for Basic Auth
                return ConnectionTestResult(latencyMs: latency, gatewayVersion: nil, opencodeVersion: nil, opencodeUp: true)
            }
            guard (200..<300).contains(res.statusCode) else {
                throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
            }
            let info = try decode(OpenCodeServerInfo.self, from: data)
            return ConnectionTestResult(latencyMs: latency, gatewayVersion: nil, opencodeVersion: info.version, opencodeUp: true)
        }
    }

    public func login(
        username: String,
        password: String,
        deviceId: String,
        deviceName: String,
        platform: String
    ) async throws -> LoginSuccessResponse {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }

        if profile.mode == .direct {
            let effectiveUser = username.isEmpty ? "opencode" : username
            let basic = Data("\(effectiveUser):\(password)".utf8).base64EncodedString()
            var req = URLRequest(url: base.appendingPathComponent("api/info"))
            req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
            let (data, res) = try await performRaw(req)
            if res.statusCode == 401 {
                throw OpenCodeAPIError.unauthorized(message: "用户名或密码错误", remainingAttempts: nil)
            }
            guard (200..<300).contains(res.statusCode) else {
                throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
            }
            let creds = StoredCredentials(accessToken: basic, basicPassword: password)
            try credentialStore.saveCredentials(creds)
            return LoginSuccessResponse(
                accessToken: basic,
                refreshToken: nil,
                expiresIn: nil,
                deviceId: deviceId,
                user: .init(id: effectiveUser, username: effectiveUser),
                totpRequired: false,
                ticket: nil
            )
        }

        var req = URLRequest(url: base.appendingPathComponent("auth/login"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = LoginRequestPayload(
            username: username,
            password: password,
            device: .init(id: deviceId, name: deviceName, platform: platform)
        )
        req.httpBody = try JSONEncoder().encode(payload)

        let (data, res) = try await performRaw(req)
        guard (200..<300).contains(res.statusCode) else {
            throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
        }
        let decoded = try decode(LoginSuccessResponse.self, from: data)
        if let access = decoded.accessToken {
            let exp = decoded.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) }
            try credentialStore.saveCredentials(
                StoredCredentials(
                    accessToken: access,
                    refreshToken: decoded.refreshToken,
                    expiresAt: exp,
                    deviceId: decoded.deviceId
                )
            )
        }
        return decoded
    }

    public func verifyTotp(ticket: String, code: String) async throws -> LoginSuccessResponse {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }
        var req = URLRequest(url: base.appendingPathComponent("auth/totp"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["ticket": ticket, "code": code])

        let (data, res) = try await performRaw(req)
        guard (200..<300).contains(res.statusCode) else {
            throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
        }
        let decoded = try decode(LoginSuccessResponse.self, from: data)
        if let access = decoded.accessToken {
            let exp = decoded.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) }
            try credentialStore.saveCredentials(
                StoredCredentials(
                    accessToken: access,
                    refreshToken: decoded.refreshToken,
                    expiresAt: exp,
                    deviceId: decoded.deviceId
                )
            )
        }
        return decoded
    }

    public func logout() async {
        if profile.mode == .gateway {
            _ = try? await sendAuthenticated(path: "/auth/logout", method: "POST")
        }
        try? credentialStore.clearCredentials()
    }

    public func listDevices() async throws -> [GatewayDevice] {
        guard profile.mode == .gateway else { return [] }
        let data = try await sendAuthenticated(path: "/auth/devices")
        return try decode(GatewayDevicesResponse.self, from: data).devices
    }

    public func revokeDevice(id: String) async throws {
        guard profile.mode == .gateway else { return }
        _ = try await sendAuthenticated(path: "/auth/devices/\(id)", method: "DELETE")
    }

    public func changePassword(currentPassword: String, newPassword: String) async throws {
        guard profile.mode == .gateway else {
            throw OpenCodeAPIError.forbidden(message: "直连模式下请在服务器环境变量中修改 OPENCODE_SERVER_PASSWORD")
        }
        let payload = try JSONSerialization.data(withJSONObject: [
            "currentPassword": currentPassword,
            "newPassword": newPassword
        ])
        let data = try await sendAuthenticated(path: "/auth/password", method: "POST", body: payload)
        let res = try decode(ChangePasswordResponse.self, from: data)
        let prev = try? credentialStore.loadCredentials()
        try credentialStore.saveCredentials(
            StoredCredentials(
                accessToken: res.accessToken,
                refreshToken: res.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(res.expiresIn)),
                deviceId: prev?.deviceId
            )
        )
    }

    // MARK: - OpenCode API

    public func fetchServerInfo(directory: String? = nil) async throws -> OpenCodeServerInfo {
        let data = try await sendAuthenticated(path: "/api/info", directory: directory)
        return try decode(OpenCodeServerInfo.self, from: data)
    }

    public func listAgents(directory: String) async throws -> [AgentInfo] {
        let data = try await sendAuthenticated(path: "/api/agent", directory: directory)
        return try decode(LocationEnvelope<[AgentInfo]>.self, from: data).data
    }

    public func listModels(directory: String) async throws -> [ModelInfo] {
        let data = try await sendAuthenticated(path: "/api/model", directory: directory)
        return try decode(LocationEnvelope<[ModelInfo]>.self, from: data).data
    }

    public func fetchDefaultModel(directory: String) async throws -> ModelInfo? {
        let data = try await sendAuthenticated(path: "/api/model/default", directory: directory)
        return try decode(LocationEnvelope<ModelInfo?>.self, from: data).data
    }

    public func listDirectory(directory: String, subpath: String? = nil) async throws -> [FSEntry] {
        var query: [URLQueryItem] = []
        if let subpath = subpath, !subpath.isEmpty {
            query.append(URLQueryItem(name: "path", value: subpath))
        }
        let data = try await sendAuthenticated(path: "/api/fs/list", queryItems: query, directory: directory)
        return try decode(LocationEnvelope<[FSEntry]>.self, from: data).data
    }

    public func readFileText(directory: String, relativePath: String, maxBytes: Int = 1_048_576) async throws -> String {
        let clean = relativePath.hasPrefix("/") ? String(relativePath.dropFirst()) : relativePath
        let encodedSegments = clean
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { seg in
                seg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(seg)
            }
            .joined(separator: "/")

        let (data, res) = try await sendAuthenticatedWithResponse(
            path: "/api/fs/read/\(encodedSegments)",
            directory: directory,
            extraHeaders: ["Range": "bytes=0-\(maxBytes)"]
        )
        if res.statusCode == 206, let contentRange = res.value(forHTTPHeaderField: "Content-Range") {
            // Format: bytes 0-1048576/2097152
            if let totalStr = contentRange.split(separator: "/").last,
               let total = Int(totalStr),
               total > maxBytes {
                throw OpenCodeAPIError.fileTooLarge(maxBytes: maxBytes)
            }
        }
        if data.count > maxBytes {
            throw OpenCodeAPIError.fileTooLarge(maxBytes: maxBytes)
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func fetchVcsInfo(directory: String) async throws -> VcsInfo {
        let data = try await sendAuthenticated(path: "/api/vcs", directory: directory)
        return try decode(LocationEnvelope<VcsInfo>.self, from: data).data
    }

    public func fetchVcsStatus(directory: String) async throws -> [VcsFileStatus] {
        let data = try await sendAuthenticated(path: "/api/vcs/status", directory: directory)
        return try decode(LocationEnvelope<[VcsFileStatus]>.self, from: data).data
    }

    public func fetchVcsDiff(directory: String, mode: String = "working") async throws -> [FileDiffInfo] {
        let data = try await sendAuthenticated(
            path: "/api/vcs/diff",
            queryItems: [URLQueryItem(name: "mode", value: mode)],
            directory: directory
        )
        return try decode(LocationEnvelope<[FileDiffInfo]>.self, from: data).data
    }

    public func listSessions(directory: String, search: String? = nil) async throws -> [SessionSummary] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "directory", value: directory),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "archived", value: "false")
        ]
        if let s = search, !s.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "search", value: s))
        }
        let data = try await sendAuthenticated(path: "/api/session", queryItems: items, directory: directory)
        return try decode(PaginatedEnvelope<SessionSummary>.self, from: data).data
    }

    public func fetchActiveSessions(directory: String) async throws -> Set<String> {
        let data = try await sendAuthenticated(path: "/api/session/active", directory: directory)
        let env = try decode(DataEnvelope<[String: ActiveSessionMarker]>.self, from: data)
        return Set(env.data.keys)
    }

    public func createSession(
        directory: String,
        title: String? = nil,
        agent: String? = nil,
        model: ModelRef? = nil
    ) async throws -> SessionSummary {
        var body: [String: Any] = [
            "location": ["directory": directory]
        ]
        if let title = title, !title.isEmpty { body["title"] = title }
        if let agent = agent, !agent.isEmpty { body["agent"] = agent }
        if let model = model {
            var m: [String: Any] = ["id": model.id, "providerID": model.providerID]
            if let v = model.variant { m["variant"] = v }
            body["model"] = m
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let data = try await sendAuthenticated(path: "/api/session", method: "POST", body: payload, directory: directory)
        return try decode(DataEnvelope<SessionSummary>.self, from: data).data
    }

    public func deleteSession(directory: String, sessionID: String) async throws {
        _ = try await sendAuthenticated(path: "/api/session/\(sessionID)", method: "DELETE", directory: directory)
    }

    public func renameSession(directory: String, sessionID: String, title: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["title": title])
        _ = try await sendAuthenticated(path: "/api/session/\(sessionID)", method: "PATCH", body: payload, directory: directory)
    }

    public func switchSessionAgent(directory: String, sessionID: String, agent: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["agent": agent])
        _ = try await sendAuthenticated(path: "/api/session/\(sessionID)/agent", method: "POST", body: payload, directory: directory)
    }

    public func switchSessionModel(directory: String, sessionID: String, model: ModelRef) async throws {
        var m: [String: Any] = ["id": model.id, "providerID": model.providerID]
        if let v = model.variant { m["variant"] = v }
        let payload = try JSONSerialization.data(withJSONObject: ["model": m])
        _ = try await sendAuthenticated(path: "/api/session/\(sessionID)/model", method: "POST", body: payload, directory: directory)
    }

    public func listMessages(directory: String, sessionID: String) async throws -> [ChatMessage] {
        // Request newest 200 messages first (order=desc) so long sessions don't truncate recent turns,
        // then WireMessageDecoder normalizes them into chronological chat order (oldest at top -> newest at bottom).
        let data = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/message",
            queryItems: [
                URLQueryItem(name: "limit", value: "200"),
                URLQueryItem(name: "order", value: "desc")
            ],
            directory: directory
        )
        let env = try decode(PaginatedEnvelope<JSONValue>.self, from: data)
        return WireMessageDecoder.decodeMessages(from: Array(env.data.reversed()))
    }

    public func sendPrompt(
        directory: String,
        sessionID: String,
        text: String,
        attachedRelativeFiles: [String] = [],
        binaryAttachments: [ComposerBinaryAttachment] = []
    ) async throws {
        var dict: [String: Any] = ["text": text]
        var filesPayload: [[String: String]] = attachedRelativeFiles.map { rel in
            let clean = rel.hasPrefix("/") ? String(rel.dropFirst()) : rel
            let absPath = (directory as NSString).appendingPathComponent(clean)
            let fileURI = URL(fileURLWithPath: absPath).absoluteString
            return [
                "uri": fileURI,
                "name": clean
            ]
        }
        for att in binaryAttachments {
            filesPayload.append([
                "uri": att.dataURI,
                "name": att.name
            ])
        }
        if !filesPayload.isEmpty {
            dict["files"] = filesPayload
        }
        let payload = try JSONSerialization.data(withJSONObject: dict)
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/prompt",
            method: "POST",
            body: payload,
            directory: directory
        )
    }

    // MARK: - M2 Endpoints: Commands, File Search, Fork/Revert, Saved Permissions, Shell

    public func listCommands(directory: String) async throws -> [SlashCommandInfo] {
        let data = try await sendAuthenticated(path: "/api/command", directory: directory)
        struct WireCmd: Codable, Sendable {
            let name: String
            let description: String?
        }
        let wire = try decode(LocationEnvelope<[WireCmd]>.self, from: data).data
        var list = wire.map { SlashCommandInfo(name: $0.name, description: $0.description, isBuiltinCompact: false) }
        if !list.contains(where: { $0.name == "compact" }) {
            list.insert(SlashCommandInfo(name: "compact", description: "压缩当前会话历史上下文", isBuiltinCompact: true), at: 0)
        }
        return list
    }

    public func runSlashCommand(
        directory: String,
        sessionID: String,
        name: String,
        argumentsText: String
    ) async throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "text": argumentsText
        ])
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/command",
            method: "POST",
            body: payload,
            directory: directory
        )
    }

    public func compactSession(directory: String, sessionID: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: [String: String]())
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/compact",
            method: "POST",
            body: payload,
            directory: directory
        )
    }

    public func findFiles(directory: String, query: String, limit: Int = 20) async throws -> [FSEntry] {
        let items = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        let data = try await sendAuthenticated(path: "/api/fs/find", queryItems: items, directory: directory)
        return try decode(LocationEnvelope<[FSEntry]>.self, from: data).data
    }

    public func forkSession(directory: String, sessionID: String, beforeMessageID: String? = nil) async throws -> SessionSummary {
        var body: [String: Any] = [:]
        if let before = beforeMessageID, before.hasPrefix("msg_") {
            body["before"] = before
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let data = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/fork",
            method: "POST",
            body: payload,
            directory: directory
        )
        return try decode(DataEnvelope<SessionSummary>.self, from: data).data
    }

    public func revertSession(directory: String, sessionID: String, messageID: String, restoreFiles: Bool = true) async throws {
        let stagePayload = try JSONSerialization.data(withJSONObject: [
            "messageID": messageID,
            "files": restoreFiles
        ] as [String: Any])
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/revert/stage",
            method: "POST",
            body: stagePayload,
            directory: directory
        )
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/revert/commit",
            method: "POST",
            directory: directory
        )
    }

    public func listSavedPermissions(directory: String) async throws -> [SavedPermissionRule] {
        let data = try await sendAuthenticated(path: "/api/permission/saved", directory: directory)
        return try decode(DataEnvelope<[SavedPermissionRule]>.self, from: data).data
    }

    public func deleteSavedPermission(directory: String, id: String) async throws {
        _ = try await sendAuthenticated(path: "/api/permission/saved/\(id)", method: "DELETE", directory: directory)
    }

    public func startShellCommand(directory: String, command: String) async throws -> ShellProcessInfo {
        let payload = try JSONSerialization.data(withJSONObject: [
            "command": command,
            "cwd": directory
        ])
        let data = try await sendAuthenticated(
            path: "/api/shell",
            method: "POST",
            body: payload,
            directory: directory
        )
        return try decode(LocationEnvelope<ShellProcessInfo>.self, from: data).data
    }

    public func getShellProcess(directory: String, id: String) async throws -> ShellProcessInfo {
        let data = try await sendAuthenticated(path: "/api/shell/\(id)", directory: directory)
        return try decode(LocationEnvelope<ShellProcessInfo>.self, from: data).data
    }

    public func readShellOutput(directory: String, id: String, cursor: Int = 0, limit: Int = 65536) async throws -> ShellOutputPage {
        let items = [
            URLQueryItem(name: "cursor", value: String(cursor)),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        let data = try await sendAuthenticated(
            path: "/api/shell/\(id)/output",
            queryItems: items,
            directory: directory
        )
        return try decode(LocationEnvelope<ShellOutputPage>.self, from: data).data
    }

    public func terminateShellProcess(directory: String, id: String) async throws {
        _ = try await sendAuthenticated(path: "/api/shell/\(id)", method: "DELETE", directory: directory)
    }

    // MARK: - M3 Endpoints: Location, Worktrees, Session Stats, MCP & Interactive PTY

    public func fetchLocationInfo(directory: String) async throws -> LocationProjectInfo {
        let data = try await sendAuthenticated(path: "/api/location", directory: directory)
        return try decode(LocationProjectInfo.self, from: data)
    }

    public func listWorktrees(directory: String, projectID: String) async throws -> [WorktreeEntry] {
        let data = try await sendAuthenticated(
            path: "/api/worktree",
            queryItems: [URLQueryItem(name: "projectID", value: projectID)],
            directory: directory
        )
        return try decode([WorktreeEntry].self, from: data)
    }

    public func refreshWorktrees(directory: String, projectID: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["projectID": projectID])
        _ = try await sendAuthenticated(
            path: "/api/worktree/refresh",
            method: "POST",
            body: payload,
            directory: directory
        )
    }

    public func fetchSessionStats(directory: String) async throws -> SessionStatsInfo {
        let data = try await sendAuthenticated(
            path: "/api/experimental/session/stats",
            queryItems: [URLQueryItem(name: "tools", value: "summary")],
            directory: directory
        )
        return try decode(DataEnvelope<SessionStatsInfo>.self, from: data).data
    }

    public func listMcpServers(directory: String) async throws -> [McpServerItem] {
        let data = try await sendAuthenticated(path: "/api/mcp", directory: directory)
        return try decode(LocationEnvelope<[McpServerItem]>.self, from: data).data
    }

    public func connectMcpServer(directory: String, name: String) async throws {
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        _ = try await sendAuthenticated(
            path: "/api/experimental/mcp/\(enc)/connect",
            method: "POST",
            directory: directory
        )
    }

    public func disconnectMcpServer(directory: String, name: String) async throws {
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        _ = try await sendAuthenticated(
            path: "/api/experimental/mcp/\(enc)/disconnect",
            method: "POST",
            directory: directory
        )
    }

    public func createPtySession(directory: String, title: String = "OpenCode Remote PTY") async throws -> PtySessionInfo {
        let payload = try JSONSerialization.data(withJSONObject: [
            "cwd": directory,
            "title": title
        ])
        let data = try await sendAuthenticated(
            path: "/api/pty",
            method: "POST",
            body: payload,
            directory: directory
        )
        return try decode(LocationEnvelope<PtySessionInfo>.self, from: data).data
    }

    public func createPtyConnectTicket(directory: String, ptyID: String) async throws -> PtyConnectToken {
        let (data, _) = try await sendAuthenticatedWithResponse(
            path: "/api/pty/\(ptyID)/connect-token",
            method: "POST",
            directory: directory,
            extraHeaders: ["x-opencode-ticket": "1"]
        )
        return try decode(LocationEnvelope<PtyConnectToken>.self, from: data).data
    }

    public func removePtySession(directory: String, ptyID: String) async throws {
        _ = try await sendAuthenticated(path: "/api/pty/\(ptyID)", method: "DELETE", directory: directory)
    }

    public func makePtyWebSocketURL(directory: String, ptyID: String, ticket: String) throws -> URL {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }
        var comps = URLComponents(url: base.appendingPathComponent("api/pty/\(ptyID)/connect"), resolvingAgainstBaseURL: false)
        comps?.scheme = (base.scheme?.lowercased() == "https") ? "wss" : "ws"
        comps?.queryItems = [
            URLQueryItem(name: "ticket", value: ticket),
            URLQueryItem(name: "location[directory]", value: directory)
        ]
        guard let wsURL = comps?.url else {
            throw OpenCodeAPIError.invalidServerURL
        }
        return wsURL
    }

    public func interruptSession(directory: String, sessionID: String) async throws -> Bool {
        let data = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/interrupt",
            method: "POST",
            directory: directory
        )
        return (try? decode(InterruptSessionResponse.self, from: data).interrupted) ?? true
    }

    public func listPendingPermissions(directory: String) async throws -> [PermissionRequestItem] {
        let data = try await sendAuthenticated(path: "/api/permission/request", directory: directory)
        return try decode(LocationEnvelope<[PermissionRequestItem]>.self, from: data).data
    }

    public func replyPermission(
        directory: String,
        sessionID: String,
        requestID: String,
        decision: PermissionDecision
    ) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["decision": decision.rawValue])
        _ = try await sendAuthenticated(
            path: "/api/session/\(sessionID)/permission/\(requestID)/reply",
            method: "POST",
            body: payload,
            directory: directory
        )
    }

    // MARK: - SSE Stream Request

    public func makeEventStreamRequest(directory: String, lastEventId: String?) async throws -> (URLRequest, URLSession) {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }
        let creds = try await validCredentials(forceRefresh: false)
        var req = URLRequest(url: base.appendingPathComponent("api/event"))
        req.timeoutInterval = 3600
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(encodeDirectoryHeader(directory), forHTTPHeaderField: "x-opencode-directory")
        if let lastId = lastEventId {
            req.setValue(lastId, forHTTPHeaderField: "Last-Event-ID")
        }
        applyAuthorizationHeader(&req, credentials: creds)
        return (req, session)
    }

    public func forceRefreshTokensIfPossible() async throws {
        _ = try await validCredentials(forceRefresh: true)
    }

    // MARK: - Internal Transport & Token Refresh

    private func sendAuthenticated(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        directory: String? = nil
    ) async throws -> Data {
        let (data, _) = try await sendAuthenticatedWithResponse(
            path: path,
            method: method,
            queryItems: queryItems,
            body: body,
            directory: directory
        )
        return data
    }

    private func sendAuthenticatedWithResponse(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        directory: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (Data, HTTPURLResponse) {
        let creds = try await validCredentials(forceRefresh: false)
        let req = try buildRequest(
            path: path,
            method: method,
            queryItems: queryItems,
            body: body,
            directory: directory,
            extraHeaders: extraHeaders,
            credentials: creds
        )

        let (data, res) = try await performRaw(req)
        if res.statusCode == 401 && profile.mode == .gateway {
            // Single-flight automatic token refresh on 401 (AUTH-04)
            let refreshed = try await validCredentials(forceRefresh: true)
            let retryReq = try buildRequest(
                path: path,
                method: method,
                queryItems: queryItems,
                body: body,
                directory: directory,
                extraHeaders: extraHeaders,
                credentials: refreshed
            )
            let (retryData, retryRes) = try await performRaw(retryReq)
            guard (200..<300).contains(retryRes.statusCode) else {
                throw parseHTTPError(statusCode: retryRes.statusCode, data: retryData, headers: retryRes.allHeaderFields)
            }
            return (retryData, retryRes)
        }

        guard (200..<300).contains(res.statusCode) else {
            throw parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
        }
        return (data, res)
    }

    private func validCredentials(forceRefresh: Bool) async throws -> StoredCredentials {
        guard let current = try credentialStore.loadCredentials() else {
            throw OpenCodeAPIError.unauthorized(message: "请先登录", remainingAttempts: nil)
        }
        guard profile.mode == .gateway else {
            return current
        }
        let needsRefresh: Bool = {
            if forceRefresh { return true }
            if let exp = current.expiresAt {
                return exp.timeIntervalSinceNow < 30
            }
            return false
        }()

        guard needsRefresh else { return current }
        if let existingTask = refreshTask {
            return try await existingTask.value
        }

        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            try? credentialStore.clearCredentials()
            throw OpenCodeAPIError.unauthorized(message: "登录已过期，请重新登录", remainingAttempts: nil)
        }
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }

        let task = Task<StoredCredentials, Error> {
            var req = URLRequest(url: base.appendingPathComponent("auth/refresh"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["refreshToken": refreshToken])
            let (data, res) = try await self.performRaw(req)
            guard (200..<300).contains(res.statusCode) else {
                try? self.credentialStore.clearCredentials()
                throw self.parseHTTPError(statusCode: res.statusCode, data: data, headers: res.allHeaderFields)
            }
            let refreshed = try self.decode(RefreshTokenResponse.self, from: data)
            let next = StoredCredentials(
                accessToken: refreshed.accessToken,
                refreshToken: refreshed.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(refreshed.expiresIn)),
                deviceId: refreshed.deviceId ?? current.deviceId
            )
            try self.credentialStore.saveCredentials(next)
            return next
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func buildRequest(
        path: String,
        method: String,
        queryItems: [URLQueryItem],
        body: Data?,
        directory: String?,
        extraHeaders: [String: String],
        credentials: StoredCredentials
    ) throws -> URLRequest {
        guard let base = profile.normalizedBaseURL else {
            throw OpenCodeAPIError.invalidServerURL
        }
        let cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var comps = URLComponents(url: base.appendingPathComponent(cleanPath), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            comps?.queryItems = queryItems
        }
        guard let finalURL = comps?.url else {
            throw OpenCodeAPIError.invalidServerURL
        }
        var req = URLRequest(url: finalURL)
        req.httpMethod = method
        applyAuthorizationHeader(&req, credentials: credentials)
        if let dir = directory {
            req.setValue(encodeDirectoryHeader(dir), forHTTPHeaderField: "x-opencode-directory")
        }
        if let body = body {
            req.httpBody = body
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return req
    }

    private func applyAuthorizationHeader(_ req: inout URLRequest, credentials: StoredCredentials) {
        switch profile.mode {
        case .gateway:
            req.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        case .direct:
            req.setValue("Basic \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        }
    }

    private func encodeDirectoryHeader(_ dir: String) -> String {
        dir.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? dir
    }

    private func performRaw(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenCodeAPIError.networkError("无效的 HTTP 响应")
            }
            return (data, http)
        } catch let err as OpenCodeAPIError {
            throw err
        } catch {
            throw OpenCodeAPIError.networkError(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw OpenCodeAPIError.decodingError(error.localizedDescription)
        }
    }

    private func parseHTTPError(statusCode: Int, data: Data, headers: [AnyHashable: Any]) -> OpenCodeAPIError {
        let payload = try? JSONDecoder().decode(GatewayErrorPayload.self, from: data)
        let msg = payload?.message ?? (String(data: data, encoding: .utf8) ?? "未知错误")
        switch statusCode {
        case 401:
            return .unauthorized(message: payload?.message ?? "用户名或密码错误", remainingAttempts: payload?.remainingAttempts)
        case 403:
            return .forbidden(message: payload?.message ?? "无权访问该路径")
        case 429:
            var retry = payload?.retryAfterSeconds ?? 900
            if let hdr = headers.first(where: { String(describing: $0.key).lowercased() == "retry-after" })?.value as? String,
               let parsed = Int(hdr) {
                retry = parsed
            }
            return .rateLimited(retryAfterSeconds: retry, message: payload?.message ?? "登录失败次数过多")
        default:
            return .httpError(statusCode: statusCode, message: msg)
        }
    }
}
