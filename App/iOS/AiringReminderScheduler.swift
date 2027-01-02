import Foundation
import UserNotifications
import DokiCore
import DokiAppCore

/// Schedules repeating weekly local notifications (in Asia/Shanghai broadcast time)
/// for all subjects whose device-local airing reminder is enabled.
/// Reminder state is independent from Bangumi collections; permission is requested
/// only when the user explicitly enables a reminder.
@MainActor
final class AiringReminderScheduler {
    static let shared = AiringReminderScheduler()

    private let center = UNUserNotificationCenter.current()
    private var authorized = false

    func refresh(from model: AppModel) async {
        await refreshAuthorizationStatus()
        model.airingRemindersAuthorized = authorized
        guard authorized else { return }
        await model.loadCalendarTimes(force: false)

        let targets = model.activeAiringReminderSubjects.filter { model.isAiringReminderEnabled(for: $0) }
        await removeAllAiringRequests()

        let beijingTZ = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var beijingCalendar = Calendar(identifier: .gregorian)
        beijingCalendar.timeZone = beijingTZ

        let now = Date.now
        for subject in targets {
            guard let slot = model.resolvedReminderSlot(for: subject, now: now) else { continue }

            let content = UNMutableNotificationContent()
            content.title = "开播提醒"
            content.body = "《\(subject.title)》即将播出（\(slot.clockTime)）"
            content.sound = .default
            content.userInfo = ["subjectID": subject.id, "bgmSubjectID": subject.bgmSubjectId]

            let trigger: UNCalendarNotificationTrigger
            let identifier: String
            if let premiereFire = slot.oneShotPremiereFireDate(after: now) {
                // Not yet premiered: fire once on the exact Beijing premiere date/time
                // so weekly repeating triggers never misfire on earlier weeks before Ep 1 airs.
                var comps = beijingCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: premiereFire)
                comps.calendar = beijingCalendar
                comps.timeZone = beijingTZ
                trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                identifier = "airing-\(subject.bgmSubjectId)-premiere"
            } else {
                var components = DateComponents()
                components.calendar = beijingCalendar
                components.timeZone = beijingTZ
                components.weekday = slot.appleWeekday
                components.hour = slot.hour
                components.minute = slot.minute
                trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                identifier = "airing-\(subject.bgmSubjectId)-weekly"
            }
            let request = UNNotificationRequest(
                identifier: identifier,
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }

    /// Called from the explicit reminder action, never from app launch.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
            return true
        case .notDetermined:
            authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            return authorized
        default:
            authorized = false
            return false
        }
    }

    enum AuthorizationState: Sendable {
        case notDetermined
        case denied
        case authorized
    }

    func authorizationState() async -> AuthorizationState {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        default:
            return .notDetermined
        }
    }

    /// Removes only this subject's pending reminders so turning one reminder
    /// off cannot leave a stale notification behind.
    func cancelReminders(for subject: Subject) async {
        let ids = await pendingAiringIdentifiers(prefix: "airing-\(subject.bgmSubjectId)-")
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    func cancelAllAiringReminders() async {
        await removeAllAiringRequests()
    }

    private func removeAllAiringRequests() async {
        let ids = await pendingAiringIdentifiers(prefix: "airing-")
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    private func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        default:
            authorized = false
        }
    }

    private func pendingAiringIdentifiers(prefix: String) async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests.map(\.identifier).filter { $0.hasPrefix(prefix) })
            }
        }
    }
}
