import AppKit
import XCTest
@testable import Serein

@MainActor
final class AppUpdateCoordinatorTests: XCTestCase {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "SereinUpdateTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testFailedDownloadCanRetryClosingReadyPreservesDMGAndDiscardRemovesIt() async throws {
        _ = NSApplication.shared
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".tmp/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        let client = AppUpdateService.HTTPClient(download: { request, report in
            report?(0.5)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (source, response)
        }, data: { _ in throw AppUpdateService.ServiceError.invalidResponse })
        let service = AppUpdateService(currentVersion: "1", httpClient: client)
        let release = AppUpdateService.ReleaseInfo(
            tagName: "v2", version: "2", assetName: "Serein-2.dmg", assetID: 1,
            browserDownloadURL: URL(string: "https://example.com/Serein-2.dmg")!, size: 3, digest: nil,
            body: "### Editing\n- Press `⌘E` to edit."
        )
        let coordinator = AppUpdateCoordinator(
            tokenProvider: { nil },
            autoCheckEnabledProvider: { true },
            userDefaults: makeIsolatedDefaults()
        )
        coordinator.present(release, service: service, isAvailable: true)
        let panel = try XCTUnwrap(coordinator.prompt)
        let content = try XCTUnwrap(panel.window?.contentView)
        XCTAssertNotNil(findTextField(matching: "Press ⌘E to edit.", in: content))
        XCTAssertEqual(panel.state, .available(release))

        let primary = try XCTUnwrap(findView(identifier: "updateAction", in: content) as? NSButton)
        try Data([1]).write(to: source)
        primary.performClick(nil)
        await coordinator.download?.value
        guard case .failed = panel.state else { return XCTFail("An incomplete download must not be installable") }

        try Data([1, 2, 3]).write(to: source)
        primary.performClick(nil)
        await coordinator.download?.value
        XCTAssertEqual(panel.state, .ready(release))
        let dmg = try XCTUnwrap(coordinator.downloadedDMG)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dmg.path))
        XCTAssertTrue(coordinator.menuTitle.contains("2"))

        // Closing in `.ready` keeps the validated DMG so the user can install later.
        panel.close()
        XCTAssertNil(coordinator.prompt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dmg.path))

        // Re-invoking manual check brings back `.ready` immediately without re-downloading.
        await coordinator.checkForUpdates(userInitiated: true)
        XCTAssertEqual(coordinator.prompt?.state, .ready(release))

        // Explicit discard removes the DMG.
        coordinator.prompt?.onDiscardDownload?()
        XCTAssertNil(coordinator.prompt)
        XCTAssertNil(coordinator.downloadedDMG)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dmg.path))
    }

    func testCancelDuringDownloadReturnsToAvailableAndClosingCancelsTransfer() async throws {
        _ = NSApplication.shared
        let client = AppUpdateService.HTTPClient(download: { _, _ in
            try await Task.sleep(for: .seconds(5))
            throw AppUpdateService.ServiceError.invalidResponse
        }, data: { _ in throw AppUpdateService.ServiceError.invalidResponse })
        let coordinator = AppUpdateCoordinator(
            tokenProvider: { nil },
            autoCheckEnabledProvider: { true },
            userDefaults: makeIsolatedDefaults()
        )
        let release = AppUpdateService.ReleaseInfo(
            tagName: "v2", version: "2", assetName: "Serein-2.dmg", assetID: 1,
            browserDownloadURL: URL(string: "https://example.com/Serein-2.dmg")!, size: nil, digest: nil
        )
        coordinator.present(release, service: AppUpdateService(currentVersion: "1", httpClient: client), isAvailable: true)
        let panel = try XCTUnwrap(coordinator.prompt)
        panel.onDownload?()
        let firstDownload = try XCTUnwrap(coordinator.download)
        XCTAssertEqual(panel.state, .downloading(release))

        panel.onCancelDownload?()
        await firstDownload.value
        XCTAssertTrue(firstDownload.isCancelled)
        XCTAssertEqual(panel.state, .available(release))
        XCTAssertNotNil(coordinator.prompt)

        panel.onDownload?()
        let secondDownload = try XCTUnwrap(coordinator.download)
        panel.close()
        await secondDownload.value
        XCTAssertTrue(secondDownload.isCancelled)
        XCTAssertNil(coordinator.downloadedDMG)
        XCTAssertNil(coordinator.prompt)
    }

    func testSkipVersionSuppressesLaunchCheckButManualCheckStillShowsUpdateAndErrorsInline() async throws {
        _ = NSApplication.shared
        let defaults = makeIsolatedDefaults()
        final class Flag: @unchecked Sendable { var value = false }
        let failCheck = Flag()
        let payload = """
        {
          "tag_name": "v2.0.0",
          "body": "### What’s new\\n- **Fast** — Works cleanly.",
          "assets": [{
            "id": 7,
            "name": "Serein-2.0.0.dmg",
            "browser_download_url": "https://example.com/Serein-2.0.0.dmg",
            "size": 10
          }]
        }
        """.data(using: .utf8)!
        let client = AppUpdateService.HTTPClient { _ in
            if failCheck.value { throw AppUpdateService.ServiceError.httpStatus(503) }
            let response = HTTPURLResponse(url: URL(string: "https://api.github.com")!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            return (payload, response)
        }
        let coordinator = AppUpdateCoordinator(
            tokenProvider: { nil },
            autoCheckEnabledProvider: { true },
            serviceFactory: { AppUpdateService(currentVersion: "1.0.0", httpClient: client) },
            userDefaults: defaults
        )

        // Launch check presents new version; skipping suppresses next launch check.
        await coordinator.checkForUpdates(userInitiated: false)
        XCTAssertEqual(coordinator.prompt?.state.release?.version, "2.0.0")
        coordinator.prompt?.onSkipVersion?()
        XCTAssertNil(coordinator.prompt)
        XCTAssertEqual(coordinator.skippedVersion, "2.0.0")

        await coordinator.checkForUpdates(userInitiated: false)
        XCTAssertNil(coordinator.prompt)

        // Manual check still displays skipped version.
        await coordinator.checkForUpdates(userInitiated: true)
        XCTAssertEqual(coordinator.prompt?.state.release?.version, "2.0.0")
        coordinator.prompt?.close()

        // Manual check failure renders inline in the update card (no modal NSAlert).
        failCheck.value = true
        await coordinator.checkForUpdates(userInitiated: true)
        guard case .checkFailed = coordinator.prompt?.state else {
            return XCTFail("Expected inline checkFailed state")
        }
        coordinator.prompt?.close()
    }

    func testPendingInstallStartsOnlyWhenTerminationIsAcceptedAndRunsOnce() throws {
        let coordinator = AppUpdateCoordinator(
            tokenProvider: { nil },
            autoCheckEnabledProvider: { false },
            userDefaults: makeIsolatedDefaults()
        )
        var launchCount = 0
        coordinator.testingSetPendingInstall { launchCount += 1 }
        XCTAssertEqual(launchCount, 0)

        try coordinator.installPendingUpdate()
        XCTAssertEqual(launchCount, 1)
        try coordinator.installPendingUpdate()
        XCTAssertEqual(launchCount, 1)
    }

    func testPendingInstallFailurePropagatesToTerminationDecision() {
        let coordinator = AppUpdateCoordinator(
            tokenProvider: { nil },
            autoCheckEnabledProvider: { false },
            userDefaults: makeIsolatedDefaults()
        )
        coordinator.testingSetPendingInstall { throw AppUpdateService.ServiceError.invalidResponse }
        XCTAssertThrowsError(try coordinator.installPendingUpdate()) {
            XCTAssertEqual($0 as? AppUpdateService.ServiceError, .invalidResponse)
        }
    }
}
