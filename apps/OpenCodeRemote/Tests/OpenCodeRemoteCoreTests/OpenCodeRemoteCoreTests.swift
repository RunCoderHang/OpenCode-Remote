import XCTest
@testable import OpenCodeRemoteCore

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class OpenCodeRemoteCoreTests: XCTestCase {
    func testSSEByteAccumulatorPreservesUTF8AndEmptyLines() {
        let streamText = """
        id: evt_001
        data: {"id":"evt_001","type":"session.text.delta","data":{"sessionID":"ses_1","assistantMessageID":"msg_1","ordinal":0,"delta":"你好，OpenCode！"}}


        """
        var acc = SSEByteLineAccumulator()
        var parser = SSEFrameParser()
        var events: [OpenCodeServerEvent] = []

        for byte in Array(streamText.utf8) {
            if let line = acc.append(byte),
               let frame = parser.feedLine(line),
               let decoded = SSEFrameParser.decodeServerEvent(from: frame) {
                events.append(decoded)
            }
        }

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].id, "evt_001")
        XCTAssertEqual(events[0].type, "session.text.delta")
        XCTAssertEqual(events[0].data["delta"]?.stringValue, "你好，OpenCode！")
        XCTAssertEqual(parser.lastEventId, "evt_001")
    }

    func testRiskClassifierFlagsDangerousCommands() {
        let rmReq = PermissionRequestItem(
            id: "per_1",
            sessionID: "ses_1",
            action: "bash",
            resources: ["rm -rf /var/lib/caddy && systemctl reload caddy"]
        )
        let rmRisk = RiskClassifier.assess(request: rmReq)
        XCTAssertEqual(rmRisk.level, .high)
        XCTAssertTrue(rmRisk.requiresHoldConfirmation)
        XCTAssertFalse(rmRisk.allowsAlwaysDecision)
        XCTAssertEqual(rmRisk.matchedRule, "rm -rf")

        let forcePush = RiskClassifier.assessCommandOrTarget(action: "bash", target: "git push origin main --force")
        XCTAssertEqual(forcePush.level, .high)

        let safeRead = PermissionRequestItem(
            id: "per_2",
            sessionID: "ses_1",
            action: "read",
            resources: ["packages/server/src/auth.ts"]
        )
        XCTAssertEqual(RiskClassifier.assess(request: safeRead).level, .normal)
    }

    func testDiffParserUnifiedAndSideBySide() {
        let patch = """
        diff --git a/auth.ts b/auth.ts
        --- a/auth.ts
        +++ b/auth.ts
        @@ -10,3 +10,4 @@
         const a = 1
        -const b = 2
        +const b = 3
        +const c = 4
        """
        let lines = DiffParser.parseUnifiedPatch(patch)
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines[0].kind, .header)
        XCTAssertEqual(lines[1].kind, .context)
        XCTAssertEqual(lines[2].kind, .removed)
        XCTAssertEqual(lines[2].oldLineNumber, 11)
        XCTAssertEqual(lines[3].kind, .added)
        XCTAssertEqual(lines[3].newLineNumber, 11)
        XCTAssertEqual(lines[4].newLineNumber, 12)

        let sbs = DiffParser.toSideBySide(lines)
        XCTAssertEqual(sbs.count, 4)
        XCTAssertEqual(sbs[2].leftKind, .removed)
        XCTAssertEqual(sbs[2].rightKind, .added)
    }

    func testWireMessageDecoderSortsChronologicallyOldestTopNewestBottom() throws {
        // Simulate `/api/session/:id/message` returning newest-first (desc) items
        let rawJSON = """
        [
          {
            "id": "msg_0002",
            "type": "assistant",
            "agent": "build",
            "model": {"id": "agnes-3.0-flash", "providerID": "agnes"},
            "time": {"created": 1766500005000},
            "content": [{"type": "text", "text": "这是最新回复（应在下方）"}]
          },
          {
            "id": "msg_0001",
            "type": "user",
            "text": "这是先发出的提问（应在上方）",
            "time": {"created": 1766500001000}
          }
        ]
        """
        let items = try JSONDecoder().decode([JSONValue].self, from: Data(rawJSON.utf8))
        let decoded = WireMessageDecoder.decodeMessages(from: items)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].id, "msg_0001")
        XCTAssertEqual(decoded[0].role, .user)
        XCTAssertEqual(decoded[1].id, "msg_0002")
        XCTAssertEqual(decoded[1].role, .assistant)
    }

    @MainActor
    func testBiometricLockAutoLocksAndFallsBackAfterThreeFailures() async {
        let mockBio = MockBiometricAuthenticator(nextResult: false, name: "Touch ID")
        let lock = BiometricLockState(
            isEnabled: true,
            timeoutOption: .fiveMinutes,
            currentlyAuthenticated: true,
            authenticator: mockBio
        )
        // Cold start locks immediately
        XCTAssertTrue(lock.isLocked)

        let f1 = await lock.attemptUnlock()
        XCTAssertEqual(f1, .failed(remainingAttempts: 2))
        let f2 = await lock.attemptUnlock()
        XCTAssertEqual(f2, .failed(remainingAttempts: 1))
        let f3 = await lock.attemptUnlock()
        XCTAssertEqual(f3, .fallbackToPasswordRequired)
        XCTAssertFalse(lock.isLocked)

        // Background timeout lock
        let base = Date()
        lock.recordDidEnterBackground(at: base)
        lock.evaluateLockOnForeground(isAuthenticated: true, now: base.addingTimeInterval(120))
        XCTAssertFalse(lock.isLocked)

        lock.recordDidEnterBackground(at: base)
        lock.evaluateLockOnForeground(isAuthenticated: true, now: base.addingTimeInterval(305))
        XCTAssertTrue(lock.isLocked)

        mockBio.nextResult = true
        let ok = await lock.attemptUnlock()
        XCTAssertEqual(ok, .unlocked)
        XCTAssertFalse(lock.isLocked)
    }

    @MainActor
    func testTodoExtractionSlashCommandsAtMentionsAndMarkdownExport() {
        let tool = ChatToolCall(
            id: "call_todo",
            name: "todowrite",
            status: .completed,
            inputObject: [
                "todos": .array([
                    .object(["id": .string("1"), "content": .string("检查协议"), "status": .string("completed")]),
                    .object(["id": .string("2"), "content": .string("实现终端"), "status": .string("in_progress")])
                ])
            ]
        )
        let msgs = [
            ChatMessage(id: "msg_1", role: .user, createdAtMs: 1000, parts: [.text(ordinal: 0, text: "开始执行")]),
            ChatMessage(id: "msg_2", role: .assistant, createdAtMs: 2000, agent: "build", parts: [.tool(tool), .text(ordinal: 1, text: "已更新进度")])
        ]
        let todos = TodoExtractor.extractLatestTodos(from: msgs)
        XCTAssertEqual(todos.count, 2)
        XCTAssertTrue(todos[0].isCompleted)
        XCTAssertEqual(todos[1].status, .inProgress)

        let session = SessionSummary(
            id: "ses_1",
            parentID: nil,
            projectID: "p1",
            agent: "build",
            model: ModelRef(id: "agnes-3.0-flash", providerID: "agnes"),
            cost: nil,
            tokens: nil,
            outcome: nil,
            time: SessionTimestamps(created: 1000, updated: 2000, busy: nil, idle: nil, archived: nil),
            title: "M2 测试会话",
            location: LocationRef(directory: "/data/opencode-workspace/opencode")
        )
        let md = SessionMarkdownExporter.render(session: session, messages: msgs, workspacePath: "/data/opencode-workspace/opencode")
        XCTAssertTrue(md.contains("# M2 测试会话"))
        XCTAssertTrue(md.contains("已更新进度"))

        let tempCacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ocr-m2-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempCacheURL) }
        let store = AppStore(
            credentialStore: InMemoryCredentialStore(),
            cacheStore: LocalCacheStore(fileURL: tempCacheURL),
            autoConnectSSE: false
        )
        store.slashCommands = [
            SlashCommandInfo(name: "compact", description: "压缩上下文", isBuiltinCompact: true),
            SlashCommandInfo(name: "review", description: "审阅改动")
        ]
        store.composerText = "/rev"
        XCTAssertEqual(store.matchingSlashCommands.map(\.name), ["review"])

        store.composerText = "请检查 @src/auth"
        XCTAssertEqual(store.activeAtTokenQuery, "src/auth")
    }

    func testM3BinaryAttachmentsAndANSICleaner() throws {
        let smallData = Data([0x89, 0x50, 0x4E, 0x47])
        let att = try ComposerBinaryAttachment(name: "shot.png", mimeType: "image/png", data: smallData)
        XCTAssertTrue(att.isImage)
        XCTAssertTrue(att.dataURI.hasPrefix("data:image/png;base64,"))

        let oversized = Data(count: ComposerBinaryAttachment.maxSizeBytes + 1)
        XCTAssertThrowsError(try ComposerBinaryAttachment(name: "huge.bin", mimeType: "application/octet-stream", data: oversized))

        let dirtyANSI = "\u{1B}]0;opencode@host\u{07}\u{1B}[32mhello\u{1B}[0m worlX\u{08}d\r\n"
        XCTAssertEqual(ANSITextCleaner.clean(dirtyANSI), "hello world\n")
    }

    @MainActor
    func testAppStoreAppliesIncrementalSSEStreamingAndPermissions() {
        let tempCacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ocr-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempCacheURL) }

        let creds = InMemoryCredentialStore()
        let cache = LocalCacheStore(fileURL: tempCacheURL)
        let store = AppStore(credentialStore: creds, cacheStore: cache, autoConnectSSE: false)
        store.selectedSessionID = "ses_demo"

        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_1",
            type: "session.step.started",
            directory: "/data/opencode-workspace/opencode",
            data: [
                "sessionID": .string("ses_demo"),
                "assistantMessageID": .string("msg_a1"),
                "agent": .string("build")
            ]
        ))
        XCTAssertTrue(store.runningSessionIDs.contains("ses_demo"))

        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_2",
            type: "session.text.delta",
            directory: nil,
            data: [
                "sessionID": .string("ses_demo"),
                "assistantMessageID": .string("msg_a1"),
                "ordinal": .number(0),
                "delta": .string("正在检查 ")
            ]
        ))
        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_3",
            type: "session.text.delta",
            directory: nil,
            data: [
                "sessionID": .string("ses_demo"),
                "assistantMessageID": .string("msg_a1"),
                "ordinal": .number(0),
                "delta": .string("auth.ts…")
            ]
        ))
        XCTAssertEqual(store.currentMessages.first?.plainTextSummary, "正在检查 auth.ts…")

        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_4",
            type: "session.tool.input.started",
            directory: nil,
            data: [
                "sessionID": .string("ses_demo"),
                "assistantMessageID": .string("msg_a1"),
                "id": .string("call_1"),
                "name": .string("edit")
            ]
        ))
        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_5",
            type: "session.tool.called",
            directory: nil,
            data: [
                "sessionID": .string("ses_demo"),
                "assistantMessageID": .string("msg_a1"),
                "id": .string("call_1"),
                "input": .object([
                    "filePath": .string("src/auth.ts"),
                    "oldString": .string("ttl = 30"),
                    "newString": .string("ttl = 15")
                ])
            ]
        ))

        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_6",
            type: "permission.asked",
            directory: nil,
            data: [
                "id": .string("per_99"),
                "sessionID": .string("ses_demo"),
                "action": .string("bash"),
                "resources": .array([.string("bun test")])
            ]
        ))
        XCTAssertEqual(store.activePermissionForSheet?.id, "per_99")

        store.applyServerEvent(OpenCodeServerEvent(
            id: "evt_7",
            type: "permission.replied",
            directory: nil,
            data: [
                "sessionID": .string("ses_demo"),
                "requestID": .string("per_99"),
                "reply": .string("once")
            ]
        ))
        XCTAssertNil(store.activePermissionForSheet)
    }

    func testAPIClientAutomaticallyRefreshesOn401AndRetries() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: cfg)

        let credStore = InMemoryCredentialStore(
            initial: StoredCredentials(
                accessToken: "expired-access",
                refreshToken: "valid-refresh-1",
                expiresAt: Date().addingTimeInterval(600)
            )
        )
        let client = OpenCodeAPIClient(
            profile: ServerProfile(baseURL: "http://127.0.0.1:8080", mode: .gateway),
            credentialStore: credStore,
            session: mockSession
        )

        var refreshCalled = 0
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let auth = req.value(forHTTPHeaderField: "Authorization") ?? ""

            if path == "/api/info" {
                if auth == "Bearer expired-access" {
                    let body = Data(#"{"error":"invalid_token","message":"expired"}"#.utf8)
                    return (HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, body)
                }
                if auth == "Bearer fresh-access-2" {
                    let body = Data(#"{"version":"2.4.3","hostname":"remote-server"}"#.utf8)
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
                }
            }

            if path == "/auth/refresh" {
                refreshCalled += 1
                let body = Data(#"{"accessToken":"fresh-access-2","refreshToken":"valid-refresh-2","expiresIn":900}"#.utf8)
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
            }

            return (HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let info = try await client.fetchServerInfo(directory: "/data/opencode-workspace/opencode")
        XCTAssertEqual(info.version, "2.4.3")
        XCTAssertEqual(refreshCalled, 1)
        XCTAssertEqual(try credStore.loadCredentials()?.accessToken, "fresh-access-2")
        XCTAssertEqual(try credStore.loadCredentials()?.refreshToken, "valid-refresh-2")
    }

    func testLiveEndToEndOverSSHTunnelIfConfigured() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["OPENCODE_E2E_URL"],
              let user = env["OPENCODE_E2E_USER"],
              let pass = env["OPENCODE_E2E_PASSWORD"] else {
            return
        }

        let creds = InMemoryCredentialStore()
        let profile = ServerProfile(baseURL: url, mode: .gateway, username: user, workspaceRoot: "/data/opencode-workspace")
        let client = OpenCodeAPIClient(profile: profile, credentialStore: creds)

        let health = try await client.testConnection()
        XCTAssertTrue(health.opencodeUp)
        XCTAssertEqual(health.opencodeVersion, "2.4.3")

        let loginRes = try await client.login(
            username: user,
            password: pass,
            deviceId: "swift-xctest-e2e",
            deviceName: "Swift M1 E2E Runner",
            platform: "macOS"
        )
        XCTAssertNotNil(loginRes.accessToken)

        let rootDirs = try await client.listDirectory(directory: "/data/opencode-workspace")
        XCTAssertTrue(rootDirs.contains(where: { $0.name == "opencode" }))

        let targetDir = "/data/opencode-workspace/opencode"
        let agents = try await client.listAgents(directory: targetDir)
        XCTAssertTrue(agents.contains(where: { $0.id == "build" }))

        let models = try await client.listModels(directory: targetDir)
        XCTAssertFalse(models.isEmpty)

        // M2: Verify /api/command, /api/fs/find, /api/permission/saved, and /api/shell
        let commands = try await client.listCommands(directory: targetDir)
        XCTAssertTrue(commands.contains(where: { $0.name == "review" || $0.name == "compact" }))

        let foundFiles = try await client.findFiles(directory: targetDir, query: "auth.ts", limit: 5)
        XCTAssertTrue(foundFiles.contains(where: { $0.cleanPath.contains("auth.ts") }))

        _ = try await client.listSavedPermissions(directory: targetDir)

        let shellProc = try await client.startShellCommand(directory: targetDir, command: "pwd")
        var pwdOutput = ""
        for _ in 0..<15 {
            try await Task.sleep(nanoseconds: 150_000_000)
            let page = try await client.readShellOutput(directory: targetDir, id: shellProc.id, cursor: 0)
            if !page.output.isEmpty {
                pwdOutput = page.output
                break
            }
        }
        XCTAssertTrue(pwdOutput.contains("/data/opencode-workspace/opencode"))

        // M3: Verify Location, Worktrees, Session Stats, MCP list & live WebSocket Interactive PTY
        let loc = try await client.fetchLocationInfo(directory: targetDir)
        XCTAssertFalse(loc.project.id.isEmpty)
        _ = try await client.listWorktrees(directory: targetDir, projectID: loc.project.id)
        let stats = try await client.fetchSessionStats(directory: targetDir)
        XCTAssertGreaterThanOrEqual(stats.sessions, 0)
        _ = try await client.listMcpServers(directory: targetDir)

        // Live WebSocket PTY round-trip over SSH tunnel -> Auth Gateway -> opencode serve
        let pty = try await client.createPtySession(directory: targetDir, title: "M3 XCTest PTY")
        let ticket = try await client.createPtyConnectTicket(directory: targetDir, ptyID: pty.id)
        let wsURL = try await client.makePtyWebSocketURL(directory: targetDir, ptyID: pty.id, ticket: ticket.ticket)
        let wsTask = URLSession.shared.webSocketTask(with: wsURL)
        wsTask.resume()
        try await wsTask.send(.string("echo M3_PTY_BRIDGE_OK\n"))

        var collectedPty = ""
        for _ in 0..<25 {
            let frame = try await wsTask.receive()
            switch frame {
            case .string(let s):
                collectedPty += s
            case .data(let d):
                if d.first != 0, let s = String(data: d, encoding: .utf8) {
                    collectedPty += s
                }
            @unknown default:
                break
            }
            if collectedPty.contains("M3_PTY_BRIDGE_OK") {
                break
            }
        }
        wsTask.cancel(with: .normalClosure, reason: nil)
        try await client.removePtySession(directory: targetDir, ptyID: pty.id)
        XCTAssertTrue(collectedPty.contains("M3_PTY_BRIDGE_OK"))

        // Create & delete a live remote session
        let created = try await client.createSession(directory: targetDir, title: "SwiftUI M1 E2E Verification", agent: "build")
        XCTAssertEqual(created.location.directory, targetDir)

        // Verify live SSE stream receives server.connected
        let (sseReq, urlSession) = try await client.makeEventStreamRequest(directory: targetDir, lastEventId: nil)
        let (bytes, response) = try await urlSession.bytes(for: sseReq)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        var lineAcc = SSEByteLineAccumulator()
        var parser = SSEFrameParser()
        var firstEvent: OpenCodeServerEvent?
        for try await b in bytes {
            if let line = lineAcc.append(b),
               let frame = parser.feedLine(line),
               let evt = SSEFrameParser.decodeServerEvent(from: frame) {
                firstEvent = evt
                break
            }
        }
        XCTAssertEqual(firstEvent?.type, "server.connected")

        try await client.deleteSession(directory: targetDir, sessionID: created.id)
        await client.logout()
    }
}
