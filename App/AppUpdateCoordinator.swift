import AppKit

/// Owns update UI: menu check, launch-time check, download progress, install + relaunch.
@MainActor
final class AppUpdateCoordinator {
    private var isChecking = false
    private var manualCheckRequested = false
    private(set) var prompt: AppUpdateWindowController?
    private(set) var download: Task<Void, Never>?
    private(set) var downloadedDMG: URL?
    private var pendingInstall: (() throws -> Void)?

    private let tokenProvider: () -> String?
    private let autoCheckEnabledProvider: () -> Bool

    init(
        tokenProvider: @escaping () -> String?,
        autoCheckEnabledProvider: @escaping () -> Bool
    ) {
        self.tokenProvider = tokenProvider
        self.autoCheckEnabledProvider = autoCheckEnabledProvider
    }

    func scheduleLaunchCheck(delay: TimeInterval = 2.5) {
        guard autoCheckEnabledProvider() else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard autoCheckEnabledProvider() else { return }
            await checkForUpdates(userInitiated: false)
        }
    }

    @objc
    func checkForUpdatesFromMenu(_ sender: Any?) {
        Task { @MainActor in
            await checkForUpdates(userInitiated: true)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        if let prompt {
            if userInitiated { prompt.showWindow(nil) }
            return
        }
        if userInitiated { manualCheckRequested = true }
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            manualCheckRequested = false
        }

        let service = makeService()
        do {
            let result = try await service.checkForUpdate()
            guard manualCheckRequested || autoCheckEnabledProvider() else { return }
            switch result {
            case let .upToDate(release):
                if manualCheckRequested { present(release, service: service, isAvailable: false) }
            case let .updateAvailable(release):
                present(release, service: service, isAvailable: true)
            }
        } catch {
            if manualCheckRequested {
                presentError(error)
            } else {
                NSLog("Serein update check failed: %@", error.localizedDescription)
            }
        }
    }

    private func makeService() -> AppUpdateService {
        let configToken = tokenProvider()
        return AppUpdateService(
            currentVersion: AppUpdateService.bundleShortVersion(),
            githubToken: configToken
        )
    }

    func present(_ release: AppUpdateService.ReleaseInfo, service: AppUpdateService, isAvailable: Bool) {
        let panel = AppUpdateWindowController(release: release, currentVersion: service.currentVersion,
                                              isAvailable: isAvailable)
        prompt = panel
        panel.onClose = { [weak self] in
            self?.cancelDownload()
            self?.prompt = nil
        }
        panel.onDownload = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panel.show(.downloading)
            self.download = Task { [panel] in
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SereinUpdateDownload-\(UUID().uuidString)", isDirectory: true)
                do {
                    let url = try await service.downloadRelease(release, to: directory) { [weak panel] fraction in
                        Task { @MainActor in panel?.updateProgress(fraction) }
                    }
                    try Task.checkCancellation()
                    self.downloadedDMG = url
                    panel.show(.ready)
                } catch {
                    try? FileManager.default.removeItem(at: directory)
                    if !Task.isCancelled { panel.show(.failed(error.localizedDescription)) }
                }
            }
        }
        panel.onRestart = { [weak self] in
            guard let self, let url = self.downloadedDMG else { return }
            self.pendingInstall = {
                _ = try service.scheduleInstallAndRelaunch(dmgURL: url, destinationAppURL: Bundle.main.bundleURL)
            }
            // Termination can be cancelled while saving. A later normal quit must not install.
            defer { self.pendingInstall = nil }
            NSApp.terminate(nil)
        }
        if manualCheckRequested { panel.showWindow(nil) }
        else { panel.window?.orderFront(nil) }
    }

    func cancelDownload() {
        download?.cancel()
        download = nil
        if let downloadedDMG {
            try? FileManager.default.removeItem(at: downloadedDMG.deletingLastPathComponent())
            self.downloadedDMG = nil
        }
    }

    /// Called only after the application has accepted termination and saved its documents.
    func installPendingUpdate() throws {
        guard let pendingInstall else { return }
        try pendingInstall()
        // The installer takes ownership of the validated disk image.
        downloadedDMG = nil
        self.pendingInstall = nil
    }

    private func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = L10n.text("Update failed", "更新失败")
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.text("OK", "好"))
        alert.runModal()
    }
}

#if DEBUG
extension AppUpdateCoordinator {
    func testingSetPendingInstall(_ action: @escaping () throws -> Void) {
        pendingInstall = action
    }
}
#endif
