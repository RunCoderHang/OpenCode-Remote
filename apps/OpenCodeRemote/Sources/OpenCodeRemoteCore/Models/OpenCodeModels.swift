import Foundation

// MARK: - Wrappers

public struct LocationRef: Codable, Equatable, Hashable, Sendable {
    public let directory: String

    public init(directory: String) {
        self.directory = directory
    }
}

public struct LocationEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public let location: LocationRef
    public let data: T
}

public struct DataEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public let data: T
}

public struct PaginatedEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public struct Cursor: Codable, Sendable {
        public let previous: String?
        public let next: String?
    }
    public let data: [T]
    public let cursor: Cursor?
}

// MARK: - Server Info, Agent & Model

public struct OpenCodeServerInfo: Codable, Equatable, Sendable {
    public let version: String
    public let pid: Int?
    public let hostname: String?
    public let urls: [String]?
}

public struct AgentInfo: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let mode: String
    public let hidden: Bool
    public let model: ModelRef?
}

public struct ModelRef: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let providerID: String
    public let variant: String?

    public init(id: String, providerID: String, variant: String? = nil) {
        self.id = id
        self.providerID = providerID
        self.variant = variant
    }

    public var displayKey: String {
        "\(providerID)/\(id)"
    }
}

public struct ModelInfo: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let modelID: String
    public let providerID: String
    public let name: String
    public let status: String?
    public let enabled: Bool?

    public var uniqueKey: String { "\(providerID)/\(id)" }

    public var asRef: ModelRef {
        ModelRef(id: id, providerID: providerID)
    }
}

// MARK: - Workspace, Filesystem & VCS

public struct WorkspaceProject: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public var branch: String?
    public var lastActive: Date?
    public var pinned: Bool

    public init(name: String, path: String, branch: String? = nil, lastActive: Date? = nil, pinned: Bool = false) {
        self.name = name
        self.path = path
        self.branch = branch
        self.lastActive = lastActive
        self.pinned = pinned
    }
}

public struct FSEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public enum EntryType: String, Codable, Sendable {
        case file
        case directory
    }

    public var id: String { path }
    public let path: String
    public let type: EntryType

    public var cleanPath: String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    public var name: String {
        (cleanPath as NSString).lastPathComponent
    }

    public var isDirectory: Bool {
        type == .directory
    }
}

public struct VcsInfo: Codable, Equatable, Sendable {
    public struct BranchInfo: Codable, Equatable, Sendable {
        public let current: String?
        public let `default`: String?
    }
    public let provider: String?
    public let branch: BranchInfo

    public var displayBranch: String? {
        branch.current ?? branch.default
    }
}

public struct VcsFileStatus: Codable, Identifiable, Equatable, Sendable {
    public var id: String { file }
    public let file: String
    public let additions: Int
    public let deletions: Int
    public let status: String // "added" | "deleted" | "modified"

    public var shortBadge: String {
        switch status {
        case "added": return "A"
        case "deleted": return "D"
        default: return "M"
        }
    }
}

public struct FileDiffInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String { file }
    public let file: String
    public let patch: String
    public let additions: Int
    public let deletions: Int
    public let status: String
}

// MARK: - Sessions

public struct TokenUsageInfo: Codable, Equatable, Sendable {
    public let input: Int?
    public let output: Int?
    public let reasoning: Int?

    public init(input: Int? = nil, output: Int? = nil, reasoning: Int? = nil) {
        self.input = input
        self.output = output
        self.reasoning = reasoning
    }
}

public struct SessionTimestamps: Codable, Equatable, Sendable {
    public let created: Double
    public let updated: Double
    public let busy: Double?
    public let idle: Double?
    public let archived: Double?

    public var updatedDate: Date {
        Date(timeIntervalSince1970: updated / 1000.0)
    }

    public var createdDate: Date {
        Date(timeIntervalSince1970: created / 1000.0)
    }
}

public struct SessionSummary: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let parentID: String?
    public let projectID: String?
    public var agent: String?
    public var model: ModelRef?
    public var cost: Double?
    public var tokens: TokenUsageInfo?
    public var outcome: String? // "succeeded" | "failed" | "interrupted"
    public var time: SessionTimestamps
    public var title: String?
    public let location: LocationRef

    public var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "新会话 (\(String(id.suffix(6))))" : t
    }
}

public enum SessionRunState: String, Equatable, Sendable {
    case idle
    case running
    case waitingApproval
    case failed
    case interrupted

    public var label: String {
        switch self {
        case .idle: return "空闲"
        case .running: return "运行中"
        case .waitingApproval: return "待审批"
        case .failed: return "出错"
        case .interrupted: return "已中断"
        }
    }
}

public struct ActiveSessionMarker: Codable, Equatable, Sendable {
    public let type: String
}

public struct InterruptSessionResponse: Codable, Equatable, Sendable {
    public let interrupted: Bool
}

// MARK: - Conversation Messages & Parts

public enum ToolCallStatus: String, Codable, Equatable, Sendable {
    case streaming
    case running
    case completed
    case error

    public var label: String {
        switch self {
        case .streaming: return "生成参数…"
        case .running: return "执行中"
        case .completed: return "完成"
        case .error: return "失败"
        }
    }
}

public struct ChatToolCall: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var status: ToolCallStatus
    public var rawStreamingInput: String
    public var inputObject: [String: JSONValue]
    public var outputText: String
    public var errorMessage: String?
    public var createdAtMs: Double?
    public var completedAtMs: Double?

    public init(
        id: String,
        name: String,
        status: ToolCallStatus = .running,
        rawStreamingInput: String = "",
        inputObject: [String: JSONValue] = [:],
        outputText: String = "",
        errorMessage: String? = nil,
        createdAtMs: Double? = nil,
        completedAtMs: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.rawStreamingInput = rawStreamingInput
        self.inputObject = inputObject
        self.outputText = outputText
        self.errorMessage = errorMessage
        self.createdAtMs = createdAtMs
        self.completedAtMs = completedAtMs
    }

    public var durationText: String? {
        guard let start = createdAtMs, let end = completedAtMs, end >= start else { return nil }
        let sec = (end - start) / 1000.0
        return String(format: "%.1fs", sec)
    }

    public var summaryArgument: String {
        for key in ["filePath", "path", "file", "command", "cmd", "pattern", "query", "url", "description"] {
            if let str = inputObject[key]?.stringValue, !str.isEmpty {
                return str.replacingOccurrences(of: "\n", with: " ")
            }
        }
        if !rawStreamingInput.isEmpty {
            return rawStreamingInput.replacingOccurrences(of: "\n", with: " ")
        }
        if !inputObject.isEmpty {
            return inputObject.keys.sorted().joined(separator: ", ")
        }
        return ""
    }

    /// Extracts old/new text when the tool is `edit` or `write` for inline diff rendering.
    public var inlineEditPair: (filePath: String, oldText: String, newText: String)? {
        let lower = name.lowercased()
        guard lower.contains("edit") || lower.contains("write") || lower.contains("patch") else {
            return nil
        }
        let path = inputObject["filePath"]?.stringValue
            ?? inputObject["path"]?.stringValue
            ?? inputObject["file"]?.stringValue
            ?? name
        if let oldStr = inputObject["oldString"]?.stringValue ?? inputObject["old_string"]?.stringValue,
           let newStr = inputObject["newString"]?.stringValue ?? inputObject["new_string"]?.stringValue {
            return (path, oldStr, newStr)
        }
        if lower.contains("write"),
           let content = inputObject["content"]?.stringValue {
            return (path, "", content)
        }
        return nil
    }

    public var formattedInput: String {
        if !inputObject.isEmpty {
            return JSONValue.object(inputObject).prettyPrinted()
        }
        return rawStreamingInput
    }
}

public enum ChatPart: Identifiable, Codable, Equatable, Sendable {
    case text(ordinal: Int, text: String)
    case reasoning(ordinal: Int, text: String, durationSeconds: Int?)
    case tool(ChatToolCall)

    public var id: String {
        switch self {
        case .text(let ord, _): return "text-\(ord)"
        case .reasoning(let ord, _, _): return "reasoning-\(ord)"
        case .tool(let tc): return "tool-\(tc.id)"
        }
    }
}

public enum ChatRole: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case system
}

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let role: ChatRole
    public var createdAtMs: Double
    public var agent: String?
    public var model: ModelRef?
    public var parts: [ChatPart]
    public var errorText: String?
    public var isOptimistic: Bool

    public init(
        id: String,
        role: ChatRole,
        createdAtMs: Double,
        agent: String? = nil,
        model: ModelRef? = nil,
        parts: [ChatPart] = [],
        errorText: String? = nil,
        isOptimistic: Bool = false
    ) {
        self.id = id
        self.role = role
        self.createdAtMs = createdAtMs
        self.agent = agent
        self.model = model
        self.parts = parts
        self.errorText = errorText
        self.isOptimistic = isOptimistic
    }

    public var plainTextSummary: String {
        for part in parts {
            if case .text(_, let t) = part, !t.isEmpty {
                return t.replacingOccurrences(of: "\n", with: " ")
            }
        }
        for part in parts {
            if case .tool(let tc) = part {
                return "[\(tc.name)] \(tc.summaryArgument)"
            }
        }
        return errorText ?? ""
    }
}

// MARK: - Wire Decoding of `/api/session/:id/message`

public enum WireMessageDecoder {
    public static func decodeMessages(from rawItems: [JSONValue]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        for item in rawItems {
            guard let obj = item.objectValue,
                  let id = obj["id"]?.stringValue,
                  let type = obj["type"]?.stringValue else {
                continue
            }
            let createdMs = obj["time"]?["created"]?.doubleValue ?? (Date().timeIntervalSince1970 * 1000)

            switch type {
            case "user":
                let text = obj["text"]?.stringValue ?? ""
                result.append(
                    ChatMessage(
                        id: id,
                        role: .user,
                        createdAtMs: createdMs,
                        parts: [.text(ordinal: 0, text: text)]
                    )
                )

            case "synthetic":
                let label = obj["description"]?.stringValue ?? obj["text"]?.stringValue ?? ""
                if !label.isEmpty {
                    result.append(
                        ChatMessage(
                            id: id,
                            role: .system,
                            createdAtMs: createdMs,
                            parts: [.text(ordinal: 0, text: label)]
                        )
                    )
                }

            case "shell":
                let cmd = obj["command"]?.stringValue ?? ""
                let statusStr = obj["status"]?.stringValue ?? "completed"
                let outText = extractShellOutput(obj["output"])
                let tool = ChatToolCall(
                    id: id,
                    name: "shell",
                    status: statusStr == "running" ? .running : .completed,
                    inputObject: ["command": .string(cmd)],
                    outputText: outText,
                    createdAtMs: createdMs,
                    completedAtMs: obj["time"]?["completed"]?.doubleValue
                )
                result.append(
                    ChatMessage(
                        id: id,
                        role: .assistant,
                        createdAtMs: createdMs,
                        parts: [.tool(tool)]
                    )
                )

            case "assistant":
                let agent = obj["agent"]?.stringValue
                let model = decodeModelRef(obj["model"])
                var parts: [ChatPart] = []
                if let contentArr = obj["content"]?.arrayValue {
                    for (idx, partVal) in contentArr.enumerated() {
                        guard let pObj = partVal.objectValue,
                              let pType = pObj["type"]?.stringValue else { continue }
                        switch pType {
                        case "text":
                            let t = pObj["text"]?.stringValue ?? ""
                            parts.append(.text(ordinal: idx, text: t))
                        case "reasoning":
                            let t = pObj["text"]?.stringValue ?? ""
                            var dur: Int? = nil
                            if let c = pObj["time"]?["created"]?.doubleValue,
                               let d = pObj["time"]?["completed"]?.doubleValue,
                               d >= c {
                                dur = max(1, Int(round((d - c) / 1000.0)))
                            }
                            parts.append(.reasoning(ordinal: idx, text: t, durationSeconds: dur))
                        case "tool":
                            let toolId = pObj["id"]?.stringValue ?? "tool-\(idx)"
                            let name = pObj["name"]?.stringValue ?? "tool"
                            let stateObj = pObj["state"]?.objectValue ?? [:]
                            let stRaw = stateObj["status"]?.stringValue ?? "completed"
                            let status = ToolCallStatus(rawValue: stRaw) ?? .completed
                            let rawInput = stateObj["input"]?.stringValue ?? ""
                            let inputMap = stateObj["input"]?.objectValue ?? [:]
                            let output = extractToolContent(stateObj["content"])
                            let err = extractErrorText(stateObj["error"])
                            parts.append(
                                .tool(
                                    ChatToolCall(
                                        id: toolId,
                                        name: name,
                                        status: status,
                                        rawStreamingInput: rawInput,
                                        inputObject: inputMap,
                                        outputText: output,
                                        errorMessage: err,
                                        createdAtMs: pObj["time"]?["created"]?.doubleValue,
                                        completedAtMs: pObj["time"]?["completed"]?.doubleValue
                                    )
                                )
                            )
                        default:
                            break
                        }
                    }
                }
                let errText = extractErrorText(obj["error"])
                result.append(
                    ChatMessage(
                        id: id,
                        role: .assistant,
                        createdAtMs: createdMs,
                        agent: agent,
                        model: model,
                        parts: parts,
                        errorText: errText
                    )
                )

            case "idle":
                if let outcome = obj["outcome"]?.stringValue, outcome == "interrupted" {
                    result.append(
                        ChatMessage(
                            id: id,
                            role: .system,
                            createdAtMs: createdMs,
                            parts: [.text(ordinal: 0, text: "运行已中断")]
                        )
                    )
                } else if let err = extractErrorText(obj["error"]) {
                    result.append(
                        ChatMessage(
                            id: id,
                            role: .system,
                            createdAtMs: createdMs,
                            errorText: err
                        )
                    )
                }

            default:
                break
            }
        }
        // Guarantee chronological chat UI order: oldest at top -> newest at bottom.
        // OpenCode message IDs (`msg_<ascending>`) are lexicographically monotonic when timestamps tie.
        return result.enumerated().sorted { lhs, rhs in
            if lhs.element.createdAtMs != rhs.element.createdAtMs {
                return lhs.element.createdAtMs < rhs.element.createdAtMs
            }
            if lhs.element.id != rhs.element.id {
                return lhs.element.id < rhs.element.id
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    public static func decodeModelRef(_ val: JSONValue?) -> ModelRef? {
        guard let obj = val?.objectValue,
              let id = obj["id"]?.stringValue,
              let providerID = obj["providerID"]?.stringValue else {
            return nil
        }
        return ModelRef(id: id, providerID: providerID, variant: obj["variant"]?.stringValue)
    }

    public static func extractToolContent(_ val: JSONValue?) -> String {
        if let str = val?.stringValue { return str }
        guard let arr = val?.arrayValue else { return "" }
        var chunks: [String] = []
        for item in arr {
            if let t = item["text"]?.stringValue {
                chunks.append(t)
            } else if let uri = item["uri"]?.stringValue {
                chunks.append("[file: \(uri)]")
            }
        }
        return chunks.joined(separator: "\n")
    }

    public static func extractErrorText(_ val: JSONValue?) -> String? {
        guard let val = val, val != .null else { return nil }
        if let s = val.stringValue { return s }
        if let obj = val.objectValue {
            if let msg = obj["message"]?.stringValue { return msg }
            if let dataMsg = obj["data"]?["message"]?.stringValue { return dataMsg }
            if let tag = obj["_tag"]?.stringValue { return tag }
        }
        return nil
    }

    private static func extractShellOutput(_ val: JSONValue?) -> String {
        if let s = val?.stringValue { return s }
        if let t = val?["text"]?.stringValue { return t }
        if let out = val?["stdout"]?.stringValue { return out }
        return ""
    }
}

// MARK: - Permissions

public enum PermissionDecision: String, Codable, Sendable {
    case once
    case always
    case reject
}

public struct PermissionRequestItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionID: String
    public let action: String
    public let resources: [String]
    public let save: [String]?
    public let message: String?
    public let metadata: [String: JSONValue]?

    public init(
        id: String,
        sessionID: String,
        action: String,
        resources: [String],
        save: [String]? = nil,
        message: String? = nil,
        metadata: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.action = action
        self.resources = resources
        self.save = save
        self.message = message
        self.metadata = metadata
    }

    public var displayTarget: String {
        if !resources.isEmpty {
            return resources.joined(separator: "\n")
        }
        if let cmd = metadata?["command"]?.stringValue {
            return cmd
        }
        return message ?? action
    }
}

// MARK: - M2 Models: Slash Commands, Saved Permissions, Shell, Todos & Appearance

public struct SlashCommandInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String?
    public let isBuiltinCompact: Bool

    public init(name: String, description: String? = nil, isBuiltinCompact: Bool = false) {
        self.name = name
        self.description = description
        self.isBuiltinCompact = isBuiltinCompact
    }
}

public struct SavedPermissionRule: Codable, Identifiable, Equatable, Sendable {
    public struct Timestamps: Codable, Equatable, Sendable {
        public let created: Double
        public let updated: Double
    }
    public let id: String
    public let projectID: String
    public let action: String
    public let resource: String
    public let time: Timestamps
}

public struct ShellProcessInfo: Codable, Identifiable, Equatable, Sendable {
    public struct Timestamps: Codable, Equatable, Sendable {
        public let created: Double?
        public let completed: Double?
    }
    public let id: String
    public var status: String
    public let command: String
    public let cwd: String
    public let pid: Int?
    public var exit: Int?
    public var signal: String?
    public let time: Timestamps?

    public var isRunning: Bool {
        status == "running" || status == "starting"
    }
}

public struct ShellOutputPage: Codable, Equatable, Sendable {
    public let output: String
    public let cursor: Int
    public let size: Int
    public let truncated: Bool
}

public struct TerminalExecutionRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let command: String
    public let cwd: String
    public var output: String
    public var isRunning: Bool
    public var exitCode: Int?
    public let startedAt: Date

    public init(
        id: String,
        command: String,
        cwd: String,
        output: String = "",
        isRunning: Bool = true,
        exitCode: Int? = nil,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.command = command
        self.cwd = cwd
        self.output = output
        self.isRunning = isRunning
        self.exitCode = exitCode
        self.startedAt = startedAt
    }
}

public struct SessionTodoItem: Identifiable, Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case pending = "pending"
        case inProgress = "in_progress"
        case completed = "completed"
        case cancelled = "cancelled"
    }

    public let id: String
    public let content: String
    public let status: Status
    public let priority: String?

    public var isCompleted: Bool {
        status == .completed
    }
}

public enum TodoExtractor {
    /// Extracts the most recent `todowrite` / `todo` list from a session's messages (CHAT-12).
    public static func extractLatestTodos(from messages: [ChatMessage]) -> [SessionTodoItem] {
        for msg in messages.reversed() {
            for part in msg.parts.reversed() {
                guard case .tool(let tc) = part else { continue }
                let lower = tc.name.lowercased()
                guard lower.contains("todo") else { continue }
                if let arr = tc.inputObject["todos"]?.arrayValue ?? tc.inputObject["steps"]?.arrayValue {
                    let parsed = parseTodoArray(arr)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }
        return []
    }

    private static func parseTodoArray(_ array: [JSONValue]) -> [SessionTodoItem] {
        var items: [SessionTodoItem] = []
        for (idx, val) in array.enumerated() {
            guard let obj = val.objectValue else { continue }
            let content = obj["content"]?.stringValue ?? obj["title"]?.stringValue ?? ""
            guard !content.isEmpty else { continue }
            let id = obj["id"]?.stringValue ?? "todo-\(idx)"
            let rawStatus = obj["status"]?.stringValue ?? "pending"
            let mappedStatus: SessionTodoItem.Status = {
                switch rawStatus {
                case "done", "completed": return .completed
                case "in_progress", "running": return .inProgress
                case "cancelled", "skipped": return .cancelled
                default: return .pending
                }
            }()
            items.append(
                SessionTodoItem(
                    id: id,
                    content: content,
                    status: mappedStatus,
                    priority: obj["priority"]?.stringValue
                )
            )
        }
        return items
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色"
        case .light: return "浅色"
        }
    }
}

public enum FontScaleOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case standard
    case comfortable

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: return "紧凑 (12pt)"
        case .standard: return "标准 (13pt)"
        case .comfortable: return "舒适 (15pt)"
        }
    }

    public var codeFontSize: Double {
        switch self {
        case .compact: return 11.5
        case .standard: return 12.5
        case .comfortable: return 14.0
        }
    }
}

public enum SessionMarkdownExporter {
    public static func render(session: SessionSummary, messages: [ChatMessage], workspacePath: String) -> String {
        let iso = ISO8601DateFormatter().string(from: session.time.updatedDate)
        var lines: [String] = [
            "# \(session.displayTitle)",
            "",
            "- **Session ID**: `\(session.id)`",
            "- **Workspace**: `\(workspacePath)`",
            "- **Agent**: `\(session.agent ?? "build")`",
            "- **Updated**: \(iso)",
            "",
            "---",
            ""
        ]

        for msg in messages {
            switch msg.role {
            case .user:
                lines.append("## 👤 User")
                for part in msg.parts {
                    if case .text(_, let text) = part {
                        lines.append(text)
                    }
                }
                lines.append("")

            case .assistant:
                let tag = [msg.agent, msg.model?.id].compactMap { $0 }.joined(separator: " · ")
                lines.append("## 🤖 Assistant\(tag.isEmpty ? "" : " (\(tag))")")
                for part in msg.parts {
                    switch part {
                    case .reasoning(_, let text, let dur):
                        if !text.isEmpty {
                            lines.append("<details><summary>思考过程\(dur.map { " (\($0)s)" } ?? "")</summary>\n\n\(text)\n\n</details>\n")
                        }
                    case .text(_, let text):
                        if !text.isEmpty {
                            lines.append(text)
                            lines.append("")
                        }
                    case .tool(let tc):
                        lines.append("- **Tool `\(tc.name)`** (`\(tc.status.rawValue)`): `\(tc.summaryArgument)`")
                    }
                }
                if let err = msg.errorText {
                    lines.append("> ⚠️ Error: \(err)")
                }
                lines.append("")

            case .system:
                lines.append("> ℹ️ \(msg.errorText ?? msg.plainTextSummary)\n")
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - M3 Models: Attachments, Location/Worktrees, Session Stats, MCP & PTY

public struct ComposerBinaryAttachment: Identifiable, Equatable, Sendable {
    public static let maxSizeBytes = 10 * 1024 * 1024 // 10 MB (CHAT-08)

    public let id: UUID
    public let name: String
    public let mimeType: String
    public let data: Data

    public init(id: UUID = UUID(), name: String, mimeType: String, data: Data) throws {
        if data.count > Self.maxSizeBytes {
            throw OpenCodeAPIError.fileTooLarge(maxBytes: Self.maxSizeBytes)
        }
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.data = data
    }

    public var sizeBytes: Int { data.count }

    public var isImage: Bool {
        mimeType.lowercased().hasPrefix("image/")
    }

    public var dataURI: String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }

    public static func inferMimeType(for filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "pdf": return "application/pdf"
        case "json": return "application/json"
        case "md", "txt", "log", "swift", "ts", "js", "py": return "text/plain"
        default: return "application/octet-stream"
        }
    }
}

public struct LocationProjectInfo: Codable, Equatable, Sendable {
    public struct ProjectRef: Codable, Equatable, Sendable {
        public let id: String
        public let directory: String
        public let canonical: String
    }
    public let directory: String
    public let project: ProjectRef
}

public struct WorktreeEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: String { directory }
    public let directory: String
    public let strategy: String?

    public var displayName: String {
        (directory as NSString).lastPathComponent
    }
}

public struct SessionStatsInfo: Codable, Equatable, Sendable {
    public struct ActivityDay: Codable, Identifiable, Equatable, Sendable {
        public var id: String { date }
        public let date: String
        public let steps: Int
    }
    public struct ModelBreakdown: Codable, Identifiable, Equatable, Sendable {
        public var id: String { model.displayKey + (model.variant ?? "") }
        public let model: ModelRef
        public let steps: Int
        public let tokens: TokenUsageInfo
        public let cost: Double
    }
    public struct ToolSummary: Codable, Equatable, Sendable {
        public struct Totals: Codable, Equatable, Sendable {
            public let calls: Int
            public let succeeded: Int
            public let failed: Int
            public let unfinished: Int
        }
        public let mode: String
        public let totals: Totals?
    }

    public let sessions: Int
    public let subagents: Int
    public let prompts: Int
    public let steps: Int
    public let tokens: TokenUsageInfo
    public let cost: Double
    public let tools: ToolSummary
    public let activeDays: Int
    public let streak: Int
    public let activity: [ActivityDay]
    public let models: [ModelBreakdown]
}

public struct McpServerItem: Codable, Identifiable, Equatable, Sendable {
    public struct StatusPayload: Codable, Equatable, Sendable {
        public let status: String // "connected" | "pending" | "disabled" | "failed" | "needs_auth"
        public let error: String?
    }

    public var id: String { name }
    public let name: String
    public let title: String?
    public let status: StatusPayload

    public var isConnected: Bool {
        status.status == "connected"
    }

    public var statusLabel: String {
        switch status.status {
        case "connected": return "已连接"
        case "pending": return "连接中"
        case "disabled": return "已停用"
        case "needs_auth": return "需认证"
        case "failed": return "失败"
        default: return status.status
        }
    }
}

public struct PtySessionInfo: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let command: String
    public let args: [String]?
    public let cwd: String
    public let status: String
    public let pid: Int
    public let exitCode: Int?
}

public struct PtyConnectToken: Codable, Equatable, Sendable {
    public let ticket: String
    public let expires_in: Int
}

public enum ANSITextCleaner {
    private static let oscRegex = try? NSRegularExpression(pattern: "\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)")
    private static let csiRegex = try? NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[A-Za-z]")
    private static let singleEscRegex = try? NSRegularExpression(pattern: "\u{1B}[()][A-Z0-9]|\u{1B}[=>]")

    /// Strips ANSI CSI/OSC escape sequences and normalizes CR/BS for readable SwiftUI terminal display.
    public static func clean(_ raw: String) -> String {
        var text = raw
        if let osc = oscRegex {
            text = osc.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        if let csi = csiRegex {
            text = csi.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        if let single = singleEscRegex {
            text = single.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "")

        // Process literal backspace (\u{08}) characters
        if text.contains("\u{08}") {
            var chars: [Character] = []
            for ch in text {
                if ch == "\u{08}" {
                    if !chars.isEmpty && chars.last != "\n" {
                        chars.removeLast()
                    }
                } else {
                    chars.append(ch)
                }
            }
            text = String(chars)
        }
        return text
    }
}
