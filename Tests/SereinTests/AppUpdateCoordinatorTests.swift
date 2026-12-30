import AppKit
import XCTest
@testable import Serein

@MainActor
final class AppUpdateCoordinatorTests: XCTestCase {
    func testFailedDownloadCanRetryAndWaitsForAnExplicitRestart() async throws {
        _ = NSApplication.shared
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".tmp/\(UUID().uuidString)")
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
        let coordinator = AppUpdateCoordinator(tokenProvider: { nil }, autoCheckEnabledProvider: { true })
        coordinator.present(release, service: service, isAvailable: true)
        let panel = try XCTUnwrap(coordinator.prompt)
        defer { panel.close() }
        let content = try XCTUnwrap(panel.window?.contentView)
        XCTAssertNotNil(findTextField(matching: "Press ⌘E to edit.", in: content))
        XCTAssertEqual(panel.state, .available)
        let primary = try XCTUnwrap(findView(identifier: "updateAction", in: content) as? NSButton)
        try Data([1]).write(to: source)
        primary.performClick(nil)
        await coordinator.download?.value
        guard case .failed = panel.state else { return XCTFail("An incomplete download must not be installable") }
        try Data([1, 2, 3]).write(to: source)
        primary.performClick(nil)
        await coordinator.download?.value
        XCTAssertEqual(panel.state, .ready)
        let dmg = try XCTUnwrap(coordinator.downloadedDMG)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dmg.path))
        panel.close()
        XCTAssertNil(coordinator.prompt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dmg.path))
    }

    func testClosingDuringDownloadCancelsAndPreventsInstallation() async throws {
        _ = NSApplication.shared
        let client = AppUpdateService.HTTPClient(download: { _, _ in
            try await Task.sleep(for: .seconds(5))
            throw AppUpdateService.ServiceError.invalidResponse
        }, data: { _ in throw AppUpdateService.ServiceError.invalidResponse })
        let coordinator = AppUpdateCoordinator(tokenProvider: { nil }, autoCheckEnabledProvider: { true })
        let release = AppUpdateService.ReleaseInfo(
            tagName: "v2", version: "2", assetName: "Serein-2.dmg", assetID: 1,
            browserDownloadURL: URL(string: "https://example.com/Serein-2.dmg")!, size: nil, digest: nil
        )
        coordinator.present(release, service: AppUpdateService(currentVersion: "1", httpClient: client), isAvailable: true)
        let panel = try XCTUnwrap(coordinator.prompt)
        panel.onDownload?()
        let download = try XCTUnwrap(coordinator.download)
        XCTAssertEqual(panel.state, .downloading)
        panel.close()
        await download.value
        XCTAssertTrue(download.isCancelled)
        XCTAssertNil(coordinator.downloadedDMG)
        XCTAssertNil(coordinator.prompt)
    }

    func testPendingInstallStartsOnlyWhenTerminationIsAcceptedAndRunsOnce() throws {
        let coordinator = AppUpdateCoordinator(tokenProvider: { nil }, autoCheckEnabledProvider: { false })
        var launchCount = 0
        coordinator.testingSetPendingInstall { launchCount += 1 }
        XCTAssertEqual(launchCount, 0)

        try coordinator.installPendingUpdate()
        XCTAssertEqual(launchCount, 1)
        try coordinator.installPendingUpdate()
        XCTAssertEqual(launchCount, 1)
    }

    func testPendingInstallFailurePropagatesToTerminationDecision() {
        let coordinator = AppUpdateCoordinator(tokenProvider: { nil }, autoCheckEnabledProvider: { false })
        coordinator.testingSetPendingInstall { throw AppUpdateService.ServiceError.invalidResponse }
        XCTAssertThrowsError(try coordinator.installPendingUpdate()) {
            XCTAssertEqual($0 as? AppUpdateService.ServiceError, .invalidResponse)
        }
    }
}
