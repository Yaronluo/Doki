import Foundation
import UserNotifications

extension Notification.Name {
    static let dokiOpenSubjectFromNotification = Notification.Name("doki.openSubjectFromNotification")
}

/// Makes airing reminders visible while the app is foregrounded and routes a
/// notification tap back to the subject that produced it.
final class AiringNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = AiringNotificationDelegate()
    static let pendingSubjectKey = "doki.pending.openSubject.v1"

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let subjectID = response.notification.request.content.userInfo["subjectID"] as? String else {
            return
        }
        await MainActor.run {
            // Cold launches can deliver the tap before any view subscribes.
            UserDefaults.standard.set(subjectID, forKey: Self.pendingSubjectKey)
            NotificationCenter.default.post(
                name: .dokiOpenSubjectFromNotification,
                object: subjectID
            )
        }
    }
}
