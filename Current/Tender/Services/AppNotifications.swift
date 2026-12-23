import SwiftUI
import UserNotifications

/// Shows notifications while the app is open, which iOS otherwise hides, and opens the right screen when one is tapped.
final class AppNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotifications()
    /// Kept until Home is ready, because a tap can also be what starts the app.
    static let pendingKey = "openNotification"

    /// iOS needs this before the app finishes launching, or it drops the tap that opened it.
    static func start() { UNUserNotificationCenter.current().delegate = shared }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let id = response.notification.request.identifier
            DispatchQueue.main.async { Self.open(id) }
        }
        completionHandler()
    }
    @MainActor static func open(_ id: String) {
        guard PlannedReminder.kind(of: id) != nil else { return }
        UserDefaults.standard.set(id, forKey: pendingKey)
        NotificationCenter.default.post(name: .openNotification, object: nil)
    }
    @MainActor static func takePending() -> PlannedReminder.Kind? {
        guard let id = UserDefaults.standard.string(forKey: pendingKey) else { return nil }
        UserDefaults.standard.removeObject(forKey: pendingKey)
        return PlannedReminder.kind(of: id)
    }

    static func sendTest() async throws {
        let content = UNMutableNotificationContent()
        content.title = "Notifications are working"; content.body = "Your \(AppName.text) reminders will look like this."; content.sound = .default
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: PlannedReminder.testID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
    }
}

extension Notification.Name { static let openNotification = Notification.Name("openNotification") }

/// Says when a reminder is set but iOS won't show it, with the one tap that fixes it.
struct NotificationsOffNote: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.openURL) private var openURL
    var body: some View {
        switch store.notificationPermission {
        case .denied:
            Text("Notifications are off for \(AppName.text), so reminders can’t appear.").font(.footnote).foregroundStyle(Ink.warning)
            Button("Open iPhone Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }.accessibilityIdentifier("open-notification-settings")
        case .notDetermined:
            Button("Enable Notifications") { Task { _ = await store.enableReminders() } }.accessibilityIdentifier("enable-notifications")
        default: EmptyView()
        }
    }
}
