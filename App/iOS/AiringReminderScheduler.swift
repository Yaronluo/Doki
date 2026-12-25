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

        for subject in targets {
            guard let airing = model.calendarAirings[subject.bgmSubjectId], !airing.isEnded else { continue }
            // airing.weekday is ISO 1 (Mon) .. 7 (Sun); Calendar.weekday is 1 (Sun) .. 7 (Sat).
            let rawMinutes = max(0, airing.sortMinutes(for: airing.weekday))
            let dayShift = rawMinutes / (24 * 60)
            let minuteOfDay = rawMinutes % (24 * 60)
            let shiftedISOWeekday = ((airing.weekday - 1 + dayShift) % 7) + 1
            let appleWeekday = (shiftedISOWeekday % 7) + 1

            var components = DateComponents()
            components.calendar = beijingCalendar
            components.timeZone = beijingTZ
            components.weekday = appleWeekday
            components.hour = minuteOfDay / 60
            components.minute = minuteOfDay % 60

            let content = UNMutableNotificationContent()
            content.title = "开播提醒"
            content.body = "《\(subject.title)》即将播出（\(airing.clockTime)）"
            content.sound = .default
            content.userInfo = ["subjectID": subject.id, "bgmSubjectID": subject.bgmSubjectId]

            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let request = UNNotificationRequest(
                identifier: "airing-\(subject.bgmSubjectId)-weekly",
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
