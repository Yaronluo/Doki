import Foundation
import Testing
import DokiCore
@testable import DokiAppCore

@MainActor
@Suite("Library empty states", .serialized)
struct LibraryEmptyStateTests {
    private static func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "com.doki.library-empty.tests.\(UUID().uuidString)"
        return (suiteName, UserDefaults(suiteName: suiteName)!)
    }

    private func makeSubject(id: Int, title: String) throws -> Subject {
        let payload = #"{"id":\#(id),"type":2,"name":"\#(title)","name_cn":"\#(title)","platform":"TV"}"#
        return try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
    }

    @Test func emptyLibraryDistinguishesGuestSignedInAndExpiredSession() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = InMemoryCredentialStore()
        let model = AppModel(defaults: defaults, environment: .testing(credentials: store))
        model.usesFixtures = true
        model.library.subjects = []
        model.libraryFilter = .all

        let guest = model.libraryEmptyStateSpec()
        #expect(guest.title == "还没有追番")
        #expect(guest.primaryAction.title == "登录 Bangumi")
        #expect(guest.primaryAction.action == .openAuth)
        #expect(guest.secondaryAction?.title == "前往片库找番")
        #expect(guest.secondaryAction?.action == .openCatalog)

        try store.save(Data("test-token-1234567890".utf8), name: "bangumi")
        model.accountScope = "direct:100001"
        model.cachedAccount = CachedBangumiAccount(id: 100001, username: "user", nickname: "用户", avatar: nil)
        let signedIn = model.libraryEmptyStateSpec()
        #expect(signedIn.title == "还没有追番")
        #expect(signedIn.primaryAction.title == "前往片库找番")
        #expect(signedIn.primaryAction.action == .openCatalog)
        #expect(signedIn.secondaryAction == nil)

        model.accountSessionExpired = true
        let expired = model.libraryEmptyStateSpec()
        #expect(expired.title == "登录已失效")
        #expect(expired.primaryAction.action == .openAuth)
        #expect(expired.secondaryAction == nil)
    }

    @Test func todayEmptyExplainsNoAiringAndCalendarUnavailableOffersRetry() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false
        let subject = try makeSubject(id: 5001, title: "Completed Show")
        model.catalogSubjects[subject.id] = subject
        model.followOverrides[subject.id] = .completed
        model.applyFollowOverrides()
        model.libraryFilter = .today

        // No calendar data loaded yet: do not claim there is nothing airing today.
        model.catalogDays = [:]
        let unavailable = model.libraryEmptyStateSpec()
        #expect(unavailable.title == "暂时无法确认今日放送")
        #expect(unavailable.primaryAction.action == .retryCalendar)
        #expect(unavailable.secondaryAction?.action == .selectFilter(.all))

        // Calendar has other days, so today's empty result is trustworthy.
        let weekday = Calendar.current.component(.weekday, from: .now)
        let otherWeekday = (weekday % 7) + 1
        model.catalogDays = [otherWeekday: [subject.id]]
        let emptyToday = model.libraryEmptyStateSpec()
        #expect(model.libraryEntries().isEmpty)
        #expect(emptyToday.title == "今天没有追番放送")
        #expect(emptyToday.systemImage == "calendar.badge.clock")
        #expect(emptyToday.primaryAction.title == "查看全站放送")
        #expect(emptyToday.primaryAction.action == .openCalendar)
        #expect(emptyToday.secondaryAction?.action == .selectFilter(.all))

        // A failed refresh keeps the honest unavailable state even with stale days.
        model.catalogError = "放送资料暂时无法更新，已保留上次资料。"
        #expect(model.libraryEmptyStateSpec().title == "暂时无法确认今日放送")
    }

    @Test func categoryEmptyStatesOfferTailoredCopyAndNextSteps() {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        let allDemo = DemoLibrary().subjects

        // Fixture library has watching/completed/planned and zero paused or dropped.
        model.libraryFilter = .paused
        let paused = model.libraryEmptyStateSpec()
        #expect(paused.title == "没有搁置的番")
        #expect(paused.systemImage == "pause.circle")
        #expect(paused.primaryAction.title == "回到全部追番")
        #expect(paused.primaryAction.action == .selectFilter(.all))
        #expect(paused.secondaryAction?.title == "看看在看")
        #expect(paused.secondaryAction?.action == .selectFilter(.watching))

        model.libraryFilter = .dropped
        let dropped = model.libraryEmptyStateSpec()
        #expect(dropped.title == "没有抛弃的番")
        #expect(dropped.systemImage == "xmark.circle")
        #expect(dropped.primaryAction.title == "回到全部追番")
        #expect(dropped.primaryAction.action == .selectFilter(.all))
        #expect(dropped.secondaryAction?.title == "看看在看")
        #expect(dropped.secondaryAction?.action == .selectFilter(.watching))

        // Watching empty with planned items points at the wish list.
        model.library.subjects = allDemo.filter { $0.followState == .planned }
        model.libraryFilter = .watching
        let watchingWithPlanned = model.libraryEmptyStateSpec()
        #expect(watchingWithPlanned.title == "还没有在看的番")
        #expect(watchingWithPlanned.primaryAction.action == .selectFilter(.planned))
        #expect(watchingWithPlanned.secondaryAction?.action == .selectFilter(.all))

        // Watching empty without planned items points to the catalog.
        model.library.subjects = allDemo.filter { $0.followState == .completed }
        model.libraryFilter = .watching
        let watchingWithoutPlanned = model.libraryEmptyStateSpec()
        #expect(watchingWithoutPlanned.primaryAction.action == .openCatalog)

        // Planned empty points to the catalog.
        model.libraryFilter = .planned
        let planned = model.libraryEmptyStateSpec()
        #expect(planned.title == "想看清单还是空的")
        #expect(planned.systemImage == "bookmark")
        #expect(planned.primaryAction.action == .openCatalog)
        #expect(planned.secondaryAction?.action == .selectFilter(.all))

        // Completed empty with watching points to watching.
        model.library.subjects = allDemo.filter { $0.followState == .watching }
        model.libraryFilter = .completed
        let completedWithWatching = model.libraryEmptyStateSpec()
        #expect(completedWithWatching.title == "还没有看完的作品")
        #expect(completedWithWatching.primaryAction.action == .selectFilter(.watching))
        #expect(completedWithWatching.secondaryAction?.action == .selectFilter(.all))

        // Completed empty without watching falls back to all.
        model.library.subjects = allDemo.filter { $0.followState == .planned }
        model.libraryFilter = .completed
        let completedWithoutWatching = model.libraryEmptyStateSpec()
        #expect(completedWithoutWatching.primaryAction.action == .selectFilter(.all))
        #expect(completedWithoutWatching.secondaryAction == nil)
    }

    @Test func emptyActionsNavigateTabsAuthAndFilters() {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true

        model.performLibraryEmptyAction(.openCatalog)
        #expect(model.selectedTab == .catalog)
        model.performLibraryEmptyAction(.openCalendar)
        #expect(model.selectedTab == .calendar)

        model.selectedTab = .profile
        model.profilePath = []
        model.performLibraryEmptyAction(.openAuth)
        #expect(model.profilePath.last == .bangumiAuth)

        model.libraryFilter = .today
        model.profileFocusID = nil
        model.performLibraryEmptyAction(.selectFilter(.all))
        #expect(model.libraryFilter == .all)
        #expect(model.profileFocusID == LibraryFocus.filterID(.all))
    }
}
