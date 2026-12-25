import Foundation

public enum ConnectionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case gateway = "gateway"
    case direct = "direct"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gateway: return "网关模式（推荐）"
        case .direct: return "直连模式（Basic Auth）"
        }
    }

    public var subtitle: String {
        switch self {
        case .gateway: return "账号密码 + JWT 轮换（SSH 隧道或 HTTPS）"
        case .direct: return "直接连接 opencode serve 4096 端口"
        }
    }
}

public struct ServerProfile: Codable, Equatable, Sendable {
    public var baseURL: String
    public var mode: ConnectionMode
    public var username: String
    public var workspaceRoot: String

    public init(
        baseURL: String = "http://127.0.0.1:8080",
        mode: ConnectionMode = .gateway,
        username: String = "hang",
        workspaceRoot: String = "/data/opencode-workspace"
    ) {
        self.baseURL = baseURL
        self.mode = mode
        self.username = username
        self.workspaceRoot = workspaceRoot
    }

    public var normalizedBaseURL: URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return url
    }
}

public struct StoredCredentials: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var deviceId: String?
    /// Used only in `.direct` mode where Basic Auth password is kept in Keychain.
    public var basicPassword: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        deviceId: String? = nil,
        basicPassword: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.deviceId = deviceId
        self.basicPassword = basicPassword
    }
}

public struct GatewayHealthResponse: Codable, Equatable, Sendable {
    public struct OpenCodeStatus: Codable, Equatable, Sendable {
        public let up: Bool
        public let version: String?
    }
    public let ok: Bool
    public let version: String
    public let opencode: OpenCodeStatus
}

public struct ConnectionTestResult: Equatable, Sendable {
    public let latencyMs: Int
    public let gatewayVersion: String?
    public let opencodeVersion: String?
    public let opencodeUp: Bool

    public init(latencyMs: Int, gatewayVersion: String?, opencodeVersion: String?, opencodeUp: Bool) {
        self.latencyMs = latencyMs
        self.gatewayVersion = gatewayVersion
        self.opencodeVersion = opencodeVersion
        self.opencodeUp = opencodeUp
    }
}

public struct LoginRequestPayload: Codable, Sendable {
    public struct DevicePayload: Codable, Sendable {
        public let id: String
        public let name: String
        public let platform: String
    }
    public let username: String
    public let password: String
    public let device: DevicePayload
}

public struct LoginSuccessResponse: Codable, Equatable, Sendable {
    public struct UserSummary: Codable, Equatable, Sendable {
        public let id: String
        public let username: String
    }
    public let accessToken: String?
    public let refreshToken: String?
    public let expiresIn: Int?
    public let deviceId: String?
    public let user: UserSummary?
    public let totpRequired: Bool?
    public let ticket: String?
}

public struct RefreshTokenResponse: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Int
    public let deviceId: String?
}

public struct ChangePasswordResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Int
}

public struct GatewayDevice: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let deviceKey: String
    public let name: String
    public let platform: String
    public let lastIp: String?
    public let lastActiveAt: Double
    public let createdAt: Double
    public let current: Bool

    public var lastActiveDate: Date {
        Date(timeIntervalSince1970: lastActiveAt / 1000.0)
    }
}

public struct GatewayDevicesResponse: Codable, Sendable {
    public let devices: [GatewayDevice]
}

public struct GatewayErrorPayload: Codable, Sendable {
    public let error: String?
    public let message: String?
    public let remainingAttempts: Int?
    public let retryAfterSeconds: Int?
}
