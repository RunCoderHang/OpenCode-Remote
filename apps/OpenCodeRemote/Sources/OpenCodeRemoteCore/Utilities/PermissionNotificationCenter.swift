import Foundation
import UserNotifications

/// Local notification bridge for background permission approval requests (PERM-04).
/// Safely no-ops inside unbundled `swift test` runners where `Bundle.main.bundleIdentifier` is nil.
public final class PermissionNotificationCenter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = PermissionNotificationCenter()

    public static let categoryIdentifier = "OPENCODE_PERMISSION_REQUEST"
    public static let allowOnceActionID = "ALLOW_ONCE"
    public static let rejectActionID = "REJECT"

    public var onActionDecision: (@Sendable (_ sessionID: String, _ requestID: String, _ decision: PermissionDecision) -> Void)?

    private var isConfigured = false

    private var isBundledApp: Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return false
        }
        return Bundle.main.bundleURL.pathExtension == "app"
    }

    public func configureIfAvailable() {
        guard isBundledApp, !isConfigured else { return }
        isConfigured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let allowOnce = UNNotificationAction(
            identifier: Self.allowOnceActionID,
            title: "允许一次",
            options: []
        )
        let reject = UNNotificationAction(
            identifier: Self.rejectActionID,
            title: "拒绝",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [allowOnce, reject],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func notifyPermissionAsked(_ item: PermissionRequestItem, isHighRisk: Bool) {
        guard isBundledApp else { return }
        configureIfAvailable()

        let content = UNMutableNotificationContent()
        content.title = isHighRisk ? "⚠️ 高危权限请求（需打开应用长按确认）" : "OpenCode 请求你的批准"
        content.subtitle = "操作：\(item.action)"
        content.body = item.displayTarget
        content.sound = .default
        if !isHighRisk {
            content.categoryIdentifier = Self.categoryIdentifier
        }
        content.userInfo = [
            "sessionID": item.sessionID,
            "requestID": item.id
        ]

        let req = UNNotificationRequest(
            identifier: "perm-\(item.id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        let info = response.notification.request.content.userInfo
        guard let sessionID = info["sessionID"] as? String,
              let requestID = info["requestID"] as? String else {
            return
        }
        switch response.actionIdentifier {
        case Self.allowOnceActionID:
            onActionDecision?(sessionID, requestID, .once)
        case Self.rejectActionID:
            onActionDecision?(sessionID, requestID, .reject)
        default:
            break
        }
    }
}
