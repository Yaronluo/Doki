import DokiAppCore
import DokiCore
import DokiUI
import SwiftUI
import UIKit
import XCTest
@testable import Doki

/// Renders the tvOS library sort sheet so visual review can confirm the
/// updated 「最近活动」 explanation and row layout in both appearances.
@MainActor
final class ProfileSortSheetRenderingTests: XCTestCase {
    private func makeModel() throws -> AppModel {
        let suiteName = "com.doki.tv.profile-sort.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.usesFixtures = true
        return model
    }

    func testLibrarySortSheetRendersActivityExplanationInLightAndDark() async throws {
        let model = try makeModel()
        for (name, scheme) in [
            ("tv-library-sort-sheet-dark", ColorScheme.dark),
            ("tv-library-sort-sheet-light", .light),
        ] {
            try await render(
                AnyView(
                    LibrarySortSheet(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                ),
                scheme: scheme,
                size: CGSize(width: 1920, height: 1080),
                name: name
            )
        }
    }

    func testLibraryEmptyStateRendersTodayAndUnavailableInLightAndDark() async throws {
        let model = try makeModel()
        model.library.subjects = model.library.subjects.filter { $0.followState == .completed }
        model.progress = ProgressBook()
        model.libraryFilter = .today
        XCTAssertTrue(model.libraryEntries().isEmpty)
        let today = model.libraryEmptyStateSpec()
        XCTAssertEqual(today.title, "今天没有追番放送")

        for (name, scheme) in [
            ("tv-library-empty-today-dark", ColorScheme.dark),
            ("tv-library-empty-today-light", .light),
        ] {
            try await render(
                AnyView(
                    VStack(spacing: 28) {
                        LibraryEmptyState(title: today.title, message: today.message, symbol: today.systemImage)
                            .frame(height: 220)
                        LibraryEmptyAction(
                            title: today.primaryAction.title,
                            systemImage: today.primaryAction.systemImage,
                            focused: true
                        )
                        .frame(width: 420, height: 64)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DokiTheme.pageBackground(for: scheme, pureBlack: false))
                ),
                scheme: scheme,
                size: CGSize(width: 1280, height: 520),
                name: name
            )
        }

        // Unavailable schedule state (no calendar loaded) uses neutral copy and retry.
        let unavailableSuite = "com.doki.tv.library-empty.\(UUID().uuidString)"
        let unavailableDefaults = try XCTUnwrap(UserDefaults(suiteName: unavailableSuite))
        defer { unavailableDefaults.removePersistentDomain(forName: unavailableSuite) }
        let unavailableModel = AppModel(
            defaults: unavailableDefaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        unavailableModel.usesFixtures = false
        let payload = #"{"id":7301,"type":2,"name":"Completed","name_cn":"已看完","platform":"TV"}"#
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
        unavailableModel.catalogSubjects[subject.id] = subject
        unavailableModel.followOverrides[subject.id] = .completed
        unavailableModel.applyFollowOverrides()
        unavailableModel.catalogDays = [:]
        unavailableModel.libraryFilter = .today
        let unavailable = unavailableModel.libraryEmptyStateSpec()
        XCTAssertEqual(unavailable.title, "暂时无法确认今日放送")

        try await render(
            AnyView(
                VStack(spacing: 28) {
                    LibraryEmptyState(title: unavailable.title, message: unavailable.message, symbol: unavailable.systemImage)
                        .frame(height: 220)
                    LibraryEmptyAction(
                        title: unavailable.primaryAction.title,
                        systemImage: unavailable.primaryAction.systemImage,
                        focused: true
                    )
                    .frame(width: 420, height: 64)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DokiTheme.pageBackground(for: .dark, pureBlack: false))
            ),
            scheme: .dark,
            size: CGSize(width: 1280, height: 520),
            name: "tv-library-empty-unavailable-dark"
        )
    }

    private func render(
        _ view: AnyView,
        scheme: ColorScheme,
        size: CGSize,
        name: String,
        settleMilliseconds: Int = 600
    ) async throws {
        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let host = UIHostingController(rootView: view.environment(\.colorScheme, scheme))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.backgroundColor = scheme == .dark ? .black : .white
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(settleMilliseconds))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(image.pngData())
        XCTAssertFalse(data.isEmpty)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
