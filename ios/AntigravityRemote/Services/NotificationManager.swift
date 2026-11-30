import Foundation
import UserNotifications

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    var onSelectConversation: ((String) -> Void)?
    private(set) var isAuthorized = false

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermissionIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            isAuthorized = true
            return true
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            isAuthorized = granted
            return granted
        case .denied:
            isAuthorized = false
            return false
        @unknown default:
            return false
        }
    }

    func refreshPermissionStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        isAuthorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        return settings.authorizationStatus
    }

    func schedulePushBanner(for event: PushEventItem) {
        let content = UNMutableNotificationContent()
        if let proj = event.projectName, !proj.isEmpty {
            content.title = "Antigravity · \(proj)"
        } else {
            content.title = "Antigravity"
        }
        content.subtitle = event.title
        content.body = event.body.isEmpty ? "收到新消息" : event.body
        content.sound = .default
        if !event.conversationId.isEmpty {
            content.userInfo = ["conversationId": event.conversationId]
        }

        let request = UNNotificationRequest(
            identifier: event.id,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let convId = response.notification.request.content.userInfo["conversationId"] as? String
        if let convId, !convId.isEmpty {
            Task { @MainActor in
                NotificationManager.shared.onSelectConversation?(convId)
            }
        }
        completionHandler()
    }
}
