import Foundation
import UserNotifications

/// Local arrival notification via UserNotifications (PLAN D5: fires only at the end).
@MainActor
public final class UserNotificationArrivalNotifier: ArrivalNotifying {
    private let center = UNUserNotificationCenter.current()

    public init() {}

    public func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    public func scheduleArrival(id: String, at date: Date, title: String, body: String) {
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// The app schedules nothing else, so every pending request is an arrival.
    public func cancelAll() {
        center.removeAllPendingNotificationRequests()
    }
}
