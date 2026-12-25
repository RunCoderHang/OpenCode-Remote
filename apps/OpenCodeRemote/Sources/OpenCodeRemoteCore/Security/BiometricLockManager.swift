import Foundation
import LocalAuthentication

public enum AutoLockTimeoutOption: Int, Codable, CaseIterable, Identifiable, Sendable {
    case immediate = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .immediate: return "立即"
        case .oneMinute: return "1 分钟"
        case .fiveMinutes: return "5 分钟（默认）"
        case .fifteenMinutes: return "15 分钟"
        case .thirtyMinutes: return "30 分钟"
        }
    }
}

public protocol BiometricAuthenticating: Sendable {
    func biometryDisplayName() -> String
    func authenticate(reason: String) async -> Bool
}

public struct SystemBiometricAuthenticator: BiometricAuthenticating {
    public init() {}

    public func biometryDisplayName() -> String {
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) {
            switch ctx.biometryType {
            case .faceID: return "Face ID"
            case .touchID: return "Touch ID"
            default: return "生物识别"
            }
        }
        return "系统密码 / Touch ID"
    }

    public func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        let policy: LAPolicy = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        guard ctx.canEvaluatePolicy(policy, error: &err) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            ctx.evaluatePolicy(policy, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

public final class MockBiometricAuthenticator: BiometricAuthenticating, @unchecked Sendable {
    public var nextResult: Bool
    public var name: String

    public init(nextResult: Bool = true, name: String = "Touch ID") {
        self.nextResult = nextResult
        self.name = name
    }

    public func biometryDisplayName() -> String { name }
    public func authenticate(reason: String) async -> Bool { nextResult }
}

/// Manages cold-start and background timeout locking with 3-strike fallback to password login (AUTH-05).
@MainActor
public final class BiometricLockState: ObservableObject {
    public static let maxFailedAttempts = 3

    @Published public var isEnabled: Bool
    @Published public var timeoutOption: AutoLockTimeoutOption
    @Published public private(set) var isLocked: Bool
    @Published public private(set) var failedAttempts: Int = 0
    @Published public private(set) var isAuthenticating: Bool = false

    private let authenticator: BiometricAuthenticating
    private var backgroundEnteredAt: Date?

    public init(
        isEnabled: Bool,
        timeoutOption: AutoLockTimeoutOption = .fiveMinutes,
        currentlyAuthenticated: Bool,
        authenticator: BiometricAuthenticating = SystemBiometricAuthenticator()
    ) {
        self.isEnabled = isEnabled
        self.timeoutOption = timeoutOption
        // Cold start locks immediately when biometric lock is enabled and user has stored credentials
        self.isLocked = isEnabled && currentlyAuthenticated
        self.authenticator = authenticator
    }

    public var biometryName: String {
        authenticator.biometryDisplayName()
    }

    public var remainingAttempts: Int {
        max(0, Self.maxFailedAttempts - failedAttempts)
    }

    public func lockNow() {
        guard isEnabled else { return }
        failedAttempts = 0
        isLocked = true
    }

    public func unlockForFreshLogin() {
        failedAttempts = 0
        backgroundEnteredAt = nil
        isLocked = false
    }

    public func recordDidEnterBackground(at date: Date = Date()) {
        guard isEnabled else { return }
        backgroundEnteredAt = date
    }

    public func evaluateLockOnForeground(isAuthenticated: Bool, now: Date = Date()) {
        guard isEnabled, isAuthenticated else {
            backgroundEnteredAt = nil
            return
        }
        guard let bgDate = backgroundEnteredAt else { return }
        backgroundEnteredAt = nil
        let elapsed = now.timeIntervalSince(bgDate)
        if elapsed >= TimeInterval(timeoutOption.rawValue) {
            isLocked = true
        }
    }

    public enum UnlockOutcome: Equatable {
        case unlocked
        case failed(remainingAttempts: Int)
        case fallbackToPasswordRequired
    }

    public func attemptUnlock() async -> UnlockOutcome {
        guard isLocked else { return .unlocked }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let ok = await authenticator.authenticate(reason: "解锁 OpenCode Remote 以继续访问远程服务器")
        if ok {
            failedAttempts = 0
            isLocked = false
            return .unlocked
        }

        failedAttempts += 1
        if failedAttempts >= Self.maxFailedAttempts {
            isLocked = false
            failedAttempts = 0
            return .fallbackToPasswordRequired
        }
        return .failed(remainingAttempts: remainingAttempts)
    }
}
