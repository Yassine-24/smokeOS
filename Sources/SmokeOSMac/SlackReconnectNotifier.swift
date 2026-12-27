import Foundation
import UserNotifications

enum SlackReconnectNotifier {
    static let identifier = "smokeos.slack.reconnect"

    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notifyReconnectNeeded() {
        let content = UNMutableNotificationContent()
        content.title = "smokeOS"
        content.body = "Slack needs to be reconnected. Open Settings, then Slack connection."
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
