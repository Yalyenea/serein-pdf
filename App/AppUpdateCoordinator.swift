import AppKit

/// Owns update UI: menu check, launch-time check, download progress, install + relaunch.
@MainActor
final class AppUpdateCoordinator {
    private static let skippedVersionKey = "Serein.SkippedUpdateVersion"

    private(set) var prompt: AppUpdateWindowController?
    private(set) var checkTask: Task<Void, Never>?
    private(set) var download: Task<Void, Never>?
    private(set) var downloadedDMG: URL?
    private(set) var readyRelease: AppUpdateService.ReleaseInfo?
    private var activeService: AppUpdateService?
    private var activeDownloadID: UUID?
    private var pendingInstall: (() throws -> Void)?

    private let tokenProvider: () -> String?
    private let autoCheckEnabledProvider: () -> Bool
    private let appearanceProvider: () -> NSAppearance?
    private let usesGlassProvider: () -> Bool
    private let parentWindowProvider: () -> NSWindow?
    private let serviceFactory: (() -> AppUpdateService)?
    private let userDefaults: UserDefaults

    var onReadyStateChange: (() -> Void)?

    init(
        tokenProvider: @escaping () -> String?,
        autoCheckEnabledProvider: @escaping () -> Bool,
        appearanceProvider: @escaping () -> NSAppearance? = { nil },
        usesGlassProvider: @escaping () -> Bool = { false },
        parentWindowProvider: @escaping () -> NSWindow? = { NSApp.keyWindow ?? NSApp.mainWindow },
        serviceFactory: (() -> AppUpdateService)? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.tokenProvider = tokenProvider
        self.autoCheckEnabledProvider = autoCheckEnabledProvider
        self.appearanceProvider = appearanceProvider
        self.usesGlassProvider = usesGlassProvider
        self.parentWindowProvider = parentWindowProvider
        self.serviceFactory = serviceFactory
        self.userDefaults = userDefaults
    }

    var menuTitle: String {
        if let readyRelease, downloadedDMG != nil {
            return L10n.text("Install Serein \(readyRelease.version)…", "安装 Serein \(readyRelease.version)…")
        }
        return L10n.text("Check for Updates…", "检查更新…")
    }

    var skippedVersion: String? {
        get { userDefaults.string(forKey: Self.skippedVersionKey) }
        set { userDefaults.set(newValue, forKey: Self.skippedVersionKey) }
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

    func refreshTheme(appearance: NSAppearance?, usesGlass: Bool) {
        prompt?.refreshTheme(appearance: appearance, usesGlass: usesGlass)
    }

    func checkForUpdates(userInitiated: Bool) async {
        // Re-open active download or ready-to-install card immediately on manual check.
        if let readyRelease, downloadedDMG != nil, let service = activeService {
            if userInitiated {
                present(state: .ready(readyRelease), service: service, makeKey: true)
            }
            return
        }
        if download != nil {
            if userInitiated, let prompt {
                prompt.present(
                    relativeTo: parentWindowProvider(),
                    makeKey: true,
                    appearance: appearanceProvider(),
                    usesGlass: usesGlassProvider()
                )
            }
            return
        }

        if let existingTask = checkTask {
            if userInitiated {
                let service = activeService ?? makeService()
                present(state: .checking, service: service, makeKey: true)
            }
            await existingTask.value
            return
        }

        let service = makeService()
        activeService = service
        if userInitiated {
            present(state: .checking, service: service, makeKey: true)
        }

        let task = Task { @MainActor in
            do {
                let result = try await service.checkForUpdate()
                try Task.checkCancellation()
                switch result {
                case let .upToDate(release):
                    if userInitiated || self.prompt != nil {
                        self.present(state: .current(release), service: service, makeKey: userInitiated)
                    }
                case let .updateAvailable(release):
                    if !userInitiated && self.skippedVersion == release.version {
                        return
                    }
                    if !userInitiated && !self.autoCheckEnabledProvider() {
                        return
                    }
                    self.present(state: .available(release), service: service, makeKey: userInitiated)
                }
            } catch {
                if Task.isCancelled { return }
                if userInitiated || self.prompt != nil {
                    self.present(state: .checkFailed(error.localizedDescription), service: service, makeKey: userInitiated)
                } else {
                    NSLog("Serein update check failed: %@", error.localizedDescription)
                }
            }
        }
        checkTask = task
        await task.value
        checkTask = nil
    }

    private func makeService() -> AppUpdateService {
        if let serviceFactory { return serviceFactory() }
        return AppUpdateService(
            currentVersion: AppUpdateService.bundleShortVersion(),
            githubToken: tokenProvider()
        )
    }

    func present(_ release: AppUpdateService.ReleaseInfo, service: AppUpdateService, isAvailable: Bool) {
        present(state: isAvailable ? .available(release) : .current(release), service: service, makeKey: true)
    }

    private func present(state: AppUpdateWindowController.State, service: AppUpdateService, makeKey: Bool) {
        activeService = service
        let panel: AppUpdateWindowController
        if let existing = prompt {
            panel = existing
            panel.show(state)
        } else {
            panel = AppUpdateWindowController(currentVersion: service.currentVersion, initialState: state)
            prompt = panel
            wire(panel, service: service)
        }
        panel.present(
            relativeTo: parentWindowProvider(),
            makeKey: makeKey,
            appearance: appearanceProvider(),
            usesGlass: usesGlassProvider()
        )
    }

    private func wire(_ panel: AppUpdateWindowController, service: AppUpdateService) {
        panel.onOpenReleasePage = { [weak self] release in
            let url = (self?.activeService ?? service).releasePageURL(for: release)
            NSWorkspace.shared.open(url)
        }
        panel.onRetryCheck = { [weak self] in
            guard let self else { return }
            Task { @MainActor in await self.checkForUpdates(userInitiated: true) }
        }
        panel.onSkipVersion = { [weak self, weak panel] in
            guard let self, let panel, let version = panel.state.release?.version else { return }
            self.skippedVersion = version
            panel.close()
        }
        panel.onDownload = { [weak self, weak panel] in
            guard let self, let panel, let release = panel.state.release else { return }
            self.startDownload(release: release, service: self.activeService ?? service, panel: panel)
        }
        panel.onCancelDownload = { [weak self, weak panel] in
            guard let self, let panel, let release = panel.state.release else { return }
            self.cancelActiveDownloadOnly()
            panel.show(.available(release))
        }
        panel.onDiscardDownload = { [weak self, weak panel] in
            guard let self else { return }
            self.discardDownloadedUpdate()
            panel?.close()
        }
        panel.onRestart = { [weak self] in
            guard let self, let url = self.downloadedDMG else { return }
            let installer = self.activeService ?? service
            self.pendingInstall = {
                _ = try installer.scheduleInstallAndRelaunch(dmgURL: url, destinationAppURL: Bundle.main.bundleURL)
            }
            // Termination can be cancelled while saving. A later normal quit must not install.
            defer { self.pendingInstall = nil }
            NSApp.terminate(nil)
        }
        panel.onClose = { [weak self, weak panel] in
            guard let self else { return }
            self.checkTask?.cancel()
            self.checkTask = nil
            // Closing while downloading cancels the transfer, while closing in `.ready` preserves the verified DMG.
            self.cancelActiveDownloadOnly()
            if self.prompt === panel { self.prompt = nil }
        }
    }

    private func startDownload(
        release: AppUpdateService.ReleaseInfo,
        service: AppUpdateService,
        panel: AppUpdateWindowController
    ) {
        cancelActiveDownloadOnly()
        discardDownloadedUpdate()
        let downloadID = UUID()
        activeDownloadID = downloadID
        panel.show(.downloading(release))

        download = Task { @MainActor [weak self, weak panel] in
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("SereinUpdateDownload-\(UUID().uuidString)", isDirectory: true)
            do {
                let url = try await service.downloadRelease(release, to: directory) { [weak self, weak panel] fraction in
                    Task { @MainActor in
                        guard let self, self.activeDownloadID == downloadID else { return }
                        panel?.updateProgress(fraction)
                    }
                }
                try Task.checkCancellation()
                guard let self, self.activeDownloadID == downloadID else {
                    try? FileManager.default.removeItem(at: directory)
                    return
                }
                self.download = nil
                self.activeDownloadID = nil
                self.downloadedDMG = url
                self.readyRelease = release
                self.onReadyStateChange?()
                if let panel, self.prompt === panel {
                    panel.show(.ready(release))
                }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                guard let self, self.activeDownloadID == downloadID else { return }
                self.download = nil
                self.activeDownloadID = nil
                if !Task.isCancelled, let panel, self.prompt === panel {
                    panel.show(.failed(release, error.localizedDescription))
                }
            }
        }
    }

    private func cancelActiveDownloadOnly() {
        activeDownloadID = nil
        download?.cancel()
        download = nil
    }

    func discardDownloadedUpdate() {
        if let downloadedDMG {
            try? FileManager.default.removeItem(at: downloadedDMG.deletingLastPathComponent())
            self.downloadedDMG = nil
        }
        if readyRelease != nil {
            readyRelease = nil
            onReadyStateChange?()
        }
    }

    func cancelDownload() {
        checkTask?.cancel()
        checkTask = nil
        cancelActiveDownloadOnly()
        discardDownloadedUpdate()
    }

    /// Called only after the application has accepted termination and saved its documents.
    func installPendingUpdate() throws {
        guard let pendingInstall else { return }
        try pendingInstall()
        // The installer takes ownership of the validated disk image.
        downloadedDMG = nil
        readyRelease = nil
        self.pendingInstall = nil
    }
}

#if DEBUG
extension AppUpdateCoordinator {
    func testingSetPendingInstall(_ action: @escaping () throws -> Void) {
        pendingInstall = action
    }
}
#endif
