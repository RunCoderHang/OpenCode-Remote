import Foundation

public enum PermissionRiskLevel: String, Equatable, Sendable {
    case normal
    case elevated
    case high

    public var label: String {
        switch self {
        case .normal: return "常规"
        case .elevated: return "注意"
        case .high: return "高危"
        }
    }
}

public struct RiskAssessment: Equatable, Sendable {
    public let level: PermissionRiskLevel
    public let matchedRule: String?

    public var requiresHoldConfirmation: Bool {
        level == .high
    }

    public var allowsAlwaysDecision: Bool {
        level != .high
    }
}

public enum RiskClassifier {
    private static let highRiskPatterns: [(label: String, regex: String)] = [
        ("rm -rf", #"(?:^|\s|;|&&|\|\|)rm\s+(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r|--recursive)"#),
        ("git push --force", #"git\s+push\b.*(?:\s--force\b|\s-f\b|--force-with-lease)"#),
        ("git reset --hard", #"git\s+reset\s+--hard\b"#),
        ("git clean -fd", #"git\s+clean\s+-[a-zA-Z]*f"#),
        ("SQL DROP/TRUNCATE", #"(?i)\b(?:DROP\s+(?:TABLE|DATABASE|SCHEMA)|TRUNCATE\s+TABLE)\b"#),
        ("磁盘格式化/写入", #"\b(?:mkfs(?:\.[a-z0-9]+)?|dd\s+if=)\b"#),
        ("chmod 777", #"chmod\s+(?:-R\s+)?777\b"#),
        ("系统关机/重启", #"\b(?:shutdown|reboot|poweroff|init\s+0)\b"#),
        ("kill -9", #"\bkill\s+-9\b"#)
    ]

    public static func assess(request: PermissionRequestItem) -> RiskAssessment {
        let combined = ([request.action] + request.resources + [request.message ?? ""]).joined(separator: "\n")
        return assessCommandOrTarget(action: request.action, target: combined)
    }

    public static func assessCommandOrTarget(action: String, target: String) -> RiskAssessment {
        for rule in highRiskPatterns {
            if target.range(of: rule.regex, options: .regularExpression) != nil {
                return RiskAssessment(level: .high, matchedRule: rule.label)
            }
        }
        let lowerAction = action.lowercased()
        if lowerAction.contains("bash") || lowerAction.contains("shell") || target.contains(".env") {
            return RiskAssessment(level: .elevated, matchedRule: nil)
        }
        return RiskAssessment(level: .normal, matchedRule: nil)
    }
}
