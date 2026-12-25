import Foundation

public struct CachedAppSnapshot: Codable, Sendable {
    public var profile: ServerProfile
    public var hasCompletedSetup: Bool
    public var selectedWorkspacePath: String?
    public var pinnedWorkspaces: [String]
    public var defaultAgentId: String?
    public var defaultModel: ModelRef?
    public var ignoreCommonBuildDirs: Bool
    public var recentSessions: [SessionSummary]
    public var cachedMessagesBySession: [String: [ChatMessage]]
    public var deviceIdentifier: String
    public var biometricLockEnabled: Bool
    public var autoLockTimeout: AutoLockTimeoutOption
    public var appearanceMode: AppearanceMode
    public var fontScale: FontScaleOption

    public init(
        profile: ServerProfile = ServerProfile(),
        hasCompletedSetup: Bool = false,
        selectedWorkspacePath: String? = nil,
        pinnedWorkspaces: [String] = [],
        defaultAgentId: String? = nil,
        defaultModel: ModelRef? = nil,
        ignoreCommonBuildDirs: Bool = true,
        recentSessions: [SessionSummary] = [],
        cachedMessagesBySession: [String: [ChatMessage]] = [:],
        deviceIdentifier: String = UUID().uuidString,
        biometricLockEnabled: Bool = false,
        autoLockTimeout: AutoLockTimeoutOption = .fiveMinutes,
        appearanceMode: AppearanceMode = .system,
        fontScale: FontScaleOption = .standard
    ) {
        self.profile = profile
        self.hasCompletedSetup = hasCompletedSetup
        self.selectedWorkspacePath = selectedWorkspacePath
        self.pinnedWorkspaces = pinnedWorkspaces
        self.defaultAgentId = defaultAgentId
        self.defaultModel = defaultModel
        self.ignoreCommonBuildDirs = ignoreCommonBuildDirs
        self.recentSessions = recentSessions
        self.cachedMessagesBySession = cachedMessagesBySession
        self.deviceIdentifier = deviceIdentifier
        self.biometricLockEnabled = biometricLockEnabled
        self.autoLockTimeout = autoLockTimeout
        self.appearanceMode = appearanceMode
        self.fontScale = fontScale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profile = (try? c.decode(ServerProfile.self, forKey: .profile)) ?? ServerProfile()
        self.hasCompletedSetup = (try? c.decode(Bool.self, forKey: .hasCompletedSetup)) ?? false
        self.selectedWorkspacePath = try? c.decode(String.self, forKey: .selectedWorkspacePath)
        self.pinnedWorkspaces = (try? c.decode([String].self, forKey: .pinnedWorkspaces)) ?? []
        self.defaultAgentId = try? c.decode(String.self, forKey: .defaultAgentId)
        self.defaultModel = try? c.decode(ModelRef.self, forKey: .defaultModel)
        self.ignoreCommonBuildDirs = (try? c.decode(Bool.self, forKey: .ignoreCommonBuildDirs)) ?? true
        self.recentSessions = (try? c.decode([SessionSummary].self, forKey: .recentSessions)) ?? []
        self.cachedMessagesBySession = (try? c.decode([String: [ChatMessage]].self, forKey: .cachedMessagesBySession)) ?? [:]
        self.deviceIdentifier = (try? c.decode(String.self, forKey: .deviceIdentifier)) ?? UUID().uuidString
        self.biometricLockEnabled = (try? c.decode(Bool.self, forKey: .biometricLockEnabled)) ?? false
        self.autoLockTimeout = (try? c.decode(AutoLockTimeoutOption.self, forKey: .autoLockTimeout)) ?? .fiveMinutes
        self.appearanceMode = (try? c.decode(AppearanceMode.self, forKey: .appearanceMode)) ?? .system
        self.fontScale = (try? c.decode(FontScaleOption.self, forKey: .fontScale)) ?? .standard
    }
}

public final class LocalCacheStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    public static let maxCachedSessions = 50

    public init(fileURL: URL? = nil) {
        if let fileURL = fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let dir = base.appendingPathComponent("OpenCodeRemote", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("cache-v1.json")
        }
    }

    public func load() -> CachedAppSnapshot {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(CachedAppSnapshot.self, from: data) else {
            return CachedAppSnapshot()
        }
        return decoded
    }

    public func save(_ snapshot: CachedAppSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        var trimmed = snapshot
        if trimmed.recentSessions.count > Self.maxCachedSessions {
            trimmed.recentSessions = Array(trimmed.recentSessions.prefix(Self.maxCachedSessions))
        }
        let allowedIDs = Set(trimmed.recentSessions.map(\.id))
        if trimmed.cachedMessagesBySession.count > Self.maxCachedSessions {
            trimmed.cachedMessagesBySession = trimmed.cachedMessagesBySession.filter { allowedIDs.contains($0.key) }
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(trimmed) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public func clearSessionCache() {
        var snap = load()
        snap.recentSessions = []
        snap.cachedMessagesBySession = [:]
        save(snap)
    }

    public func approximateSizeBytes() -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }
}
