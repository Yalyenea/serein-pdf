import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private static let recentFilesCleanupInterval: TimeInterval = 60 * 60 * 24
    private static let recentFilesCleanupDateKey = "Serein.RecentFilesCleanup.lastDate"
    var mainWindowControllers: [UUID: MainWindowController] = [:]
    var settingsWindowController: SettingsWindowController?
    var documentStore: DocumentStore!
    var appConfiguration: AppConfiguration = .default
    var configStore: AppConfigurationStore?
    var appearanceObservation: NSKeyValueObservation?
    private(set) var temporaryAppearanceMode: AppearanceMode?
    var readerShortcutsController: ReaderShortcutsController?
    var themePaletteController: ThemePaletteController?
    var commandPaletteController: CommandPaletteController?
    var recentFilesPaletteController: RecentFilesPaletteController?
    var recentFilesPaletteWindowID: UUID?
    var libraryPaletteController: PDFLibraryPaletteController?
    var openTabsPaletteController: OpenTabsPaletteController?
    var openTabsPaletteWindowID: UUID?
    var sharingServicePicker: NSSharingServicePicker?
    var temporaryShareDirectories: [URL] = []
    var displayedRecentDocumentURLs: [URL]?
    lazy var menus = LocalizedMenus()

    @MainActor
    struct LocalizedMenus {
        let recentFilesMenu = NSMenu(title: L10n.text("Recent", "最近"))
        let windowMenu = NSMenu(title: L10n.text("Window", "窗口"))
        let moveCurrentPDFToWindowMenu = NSMenu(title: L10n.text("Move Tab to Window", "将标签页移至窗口"))
        let moveCurrentPDFToWindowItem = NSMenuItem(
            title: L10n.text("Move Tab to Window", "将标签页移至窗口"),
            action: nil,
            keyEquivalent: ""
        )
        let openWithMenu = NSMenu(title: L10n.text("Open With", "打开方式"))
        let openWithItem = NSMenuItem(title: L10n.text("Open With", "打开方式"), action: nil, keyEquivalent: "")
    }
    var autoSaveTimer: Timer?
    var isAutoSaveRunning = false
    var lastRecentFilesCleanupDate: Date?
    var reportedAutoSaveFailureURLs: Set<URL> = []
    var pendingOpenURLs: [URL] = []
    let sereinOpenURLResolver = SereinOpenURLResolver()
    let openDocumentSelectionResolver = OpenDocumentSelectionResolver()
    let securityScopedAccessController = SecurityScopedAccessController()
    let codexShareCoordinator = CodexShareCoordinator()
    let externalApplicationService = ExternalApplicationService()
    var cachedShortcutHandlerMap: [ShortcutCommand: ReaderShortcutsController.ShortcutHandler]?
    struct CommandWindowContext {
        let windowID: UUID?
    }
    var commandWindowContext: CommandWindowContext?
    var appUpdateCoordinator: AppUpdateCoordinator?
    var mainWindowController: MainWindowController? {
        currentWindowController()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false

        do {
            let configStore = try AppConfigurationStore()
            self.configStore = configStore
            appConfiguration = try configStore.load()
            L10n.configure(appConfiguration.language)
            let access = securityScopedAccessController.sync(access: appConfiguration.access)
            if access != appConfiguration.access {
                appConfiguration.access = access
                try configStore.save(appConfiguration)
            }
        } catch {
            presentConfigurationError(error)
            NSApp.terminate(nil)
            return
        }

        applyApplicationAppearance()
        documentStore = DocumentStore(appConfiguration: appConfiguration)
        documentStore.onPDFToolbarChange = { [weak self] options in
            guard let self, options != self.appConfiguration.layout.pdfToolbar else { return }
            var config = self.appConfiguration
            config.layout.pdfToolbar = options
            self.applyUpdatedConfiguration(config)
        }
        documentStore.noteRecentDocumentURL = { url in
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }
        try? documentStore.restorePersistedState()
        installMainMenu()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.refreshThemeChromeIfFollowingSystem()
            }
        }
        observeMenuStateChanges()
        readerShortcutsController = ReaderShortcutsController(
            shortcutsProvider: { [weak self] in
                self?.appConfiguration.shortcuts.bindings ?? [:]
            },
            handlerProvider: { [weak self] in
                self?.shortcutHandlerMap() ?? [:]
            },
            isAnnotationModeEnabledProvider: { [weak self] window in
                guard let self else { return false }
                return self.mainWindowControllers.values.first {
                    $0.window === window
                }?.isAnnotationModeEnabled == true
            },
            isSplitEnabledProvider: { [weak self] window in
                guard let self else { return false }
                return self.mainWindowControllers.values.first {
                    $0.window === window
                }?.isReaderSplitEnabled == true
            },
            bookPageTurnHandler: { [weak self] direction, window in
                guard let self,
                      let entry = self.mainWindowControllers.first(where: { $0.value.window === window }),
                      self.documentStore.activeSession(in: entry.key)?.displayMode.usesBookLayout == true else {
                    return false
                }
                if direction < 0 {
                    entry.value.goToPreviousPage()
                } else {
                    entry.value.goToNextPage()
                }
                return true
            },
            verticalPageTurnHandler: { [weak self] direction, window in
                guard let self,
                      let entry = self.mainWindowControllers.first(where: { $0.value.window === window }),
                      let session = self.documentStore.activeSession(in: entry.key),
                      !session.isBlank, !session.displayMode.usesBookLayout else { return false }
                if direction < 0 { entry.value.goToPreviousPage() }
                else { entry.value.goToNextPage() }
                return true
            }
        )

        for windowID in documentStore.windowIDs() {
            let controller = makeWindowController(windowID: windowID)
            controller.showWindow(nil)
            controller.window?.orderFront(nil)
        }
        currentWindowController()?.window?.makeKeyAndOrderFront(nil)
        runRecentFilesCleanupIfNeeded()
        updateRecentFilesMenu()
        startAutoSaveTimer()
        #if DEBUG
        let backgroundPreview = ProcessInfo.processInfo.environment["SEREIN_BACKGROUND_PREVIEW"] == "1"
        #else
        let backgroundPreview = false
        #endif
        if !backgroundPreview { NSApp.activate() }
        requestDefaultUsersAccessIfNeeded()

        if pendingOpenURLs.isEmpty == false {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            openExternalURLs(urls)
        }

        appUpdateCoordinator = AppUpdateCoordinator(
            tokenProvider: { [weak self] in
                guard let self else { return nil }
                let configToken = self.appConfiguration.updates.githubToken
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if configToken.isEmpty == false {
                    return configToken
                }
                if let env = ProcessInfo.processInfo.environment["SEREIN_GITHUB_TOKEN"]?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   env.isEmpty == false {
                    return env
                }
                if let env = ProcessInfo.processInfo.environment["GITHUB_TOKEN"]?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   env.isEmpty == false {
                    return env
                }
                return nil
            },
            autoCheckEnabledProvider: { [weak self] in
                self?.appConfiguration.updates.autoCheck ?? true
            },
            appearanceProvider: { [weak self] in
                guard let self else { return nil }
                return (self.temporaryAppearanceMode ?? self.appConfiguration.appearance.mode).appAppearance
            },
            usesGlassProvider: { [weak self] in
                self?.appConfiguration.layout.usesGlass ?? false
            },
            parentWindowProvider: { [weak self] in
                NSApp.keyWindow ?? self?.mainWindowController?.window
            }
        )
        // A modal release prompt prevents a background preview from quitting.
        if !backgroundPreview { appUpdateCoordinator?.scheduleLaunchCheck() }
    }

    func startAutoSaveTimer() {
        autoSaveTimer?.invalidate()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.runAutoSave()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoSaveTimer = timer
    }

    func runAutoSave() {
        runRecentFilesCleanupIfNeeded()
        guard isAutoSaveRunning == false else { return }
        let prepared = documentStore.prepareAutoSaveJobs()
        reportAutoSaveErrors(prepared.errors)
        guard prepared.jobs.isEmpty == false else { return }

        isAutoSaveRunning = true
        Task { [weak self] in
            let results = await Task.detached(priority: .utility) {
                DocumentStore.performAutoSaveJobs(prepared.jobs)
            }.value
            guard let self else { return }
            self.isAutoSaveRunning = false
            self.reportAutoSaveErrors(self.documentStore.completeAutoSave(results))
        }
    }

    func reportAutoSaveErrors(_ errors: [URL: Error]) {
        if errors.isEmpty == false {
            let freshErrors = errors.filter { reportedAutoSaveFailureURLs.contains($0.key) == false }
            if freshErrors.isEmpty == false {
                reportedAutoSaveFailureURLs.formUnion(freshErrors.keys)
                presentAutoSaveErrors(freshErrors)
                NSLog("Serein auto-save failed for: %@", errors.keys.map(\.lastPathComponent).joined(separator: ", "))
            }
        }
    }

    func runRecentFilesCleanupIfNeeded() {
        let now = Date()
        let lastCleanupDate = lastRecentFilesCleanupDate
            ?? UserDefaults.standard.object(forKey: Self.recentFilesCleanupDateKey) as? Date
        if let lastCleanupDate,
           now.timeIntervalSince(lastCleanupDate) < Self.recentFilesCleanupInterval {
            self.lastRecentFilesCleanupDate = lastCleanupDate
            return
        }
        lastRecentFilesCleanupDate = now
        UserDefaults.standard.set(now, forKey: Self.recentFilesCleanupDateKey)
        documentStore.refreshRecentDocumentURLsFromStore()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, shouldSaveApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ application: NSApplication, shouldRestoreApplicationState coder: NSCoder) -> Bool {
        false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let newWindowItem = NSMenuItem(
            title: L10n.text("New Window", "新窗口"),
            action: #selector(newWindow(_:)),
            keyEquivalent: ""
        )
        newWindowItem.target = self
        let openItem = NSMenuItem(
            title: L10n.text("Open…", "打开…"),
            action: #selector(openDocument(_:)),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(newWindowItem)
        menu.addItem(openItem)
        return menu
    }

    func applicationDidResignActive(_ notification: Notification) {
        themePaletteController?.dismiss(restoreParent: false)
        commandPaletteController?.dismiss(restoreParent: false)
        recentFilesPaletteController?.close()
        libraryPaletteController?.close()
        closeOpenTabsPalette()
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindowControllers.values.forEach {
            $0.flushPendingReadingPositions()
            $0.flushWindowFrame()
        }
        documentStore?.flushPersistence()
        appUpdateCoordinator?.cancelDownload()
        cleanupTemporaryShareDirectories()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard mainWindowControllers.values.allSatisfy({ $0.finishPDFText() }),
              (currentWindowController() ?? mainWindowControllers.values.first)?.prepareForApplicationTermination() != false else {
            return .terminateCancel
        }
        do {
            try appUpdateCoordinator?.installPendingUpdate()
            return .terminateNow
        } catch {
            sender.presentError(error)
            return .terminateCancel
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.isEmpty == false else { return }
        guard documentStore != nil else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        openExternalURLs(urls)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        guard documentStore != nil else {
            pendingOpenURLs.append(url)
            return true
        }
        openExternalURLs([url])
        return true
    }

    func openExternalURLs(_ urls: [URL]) {
        mainWindowController?.hideFindBar()
        let targetWindowID = mainWindowController?.windowID ?? documentStore.defaultWindowID
        do {
            let documentURLs = try sereinOpenURLResolver.resolve(urls)
            let frontWindowID = try openResolvedDocumentURLs(documentURLs, in: targetWindowID)
            bringWindowToFront(frontWindowID)
        } catch {
            presentOpenError(error)
        }
        NSApp.activate()
    }

    func requestDefaultUsersAccessIfNeeded() {
        guard let configStore,
              let usersURL = appConfiguration.access.rootURLs.first(where: { $0.standardizedFileURL.path == "/Users" }),
              appConfiguration.access.rootBookmarkData[usersURL.standardizedFileURL.path] == nil else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = usersURL
        panel.message = L10n.text("/Users is already selected. Allow access once so Serein can keep reading documents under user folders after reinstalling.", "已选择 /Users。允许访问后，Serein 可在重新安装后继续读取用户文件夹中的文档。")
        panel.prompt = L10n.text("Allow /Users", "允许访问 /Users")

        guard panel.runModal() == .OK,
              let selectedURL = panel.urls.first?.standardizedFileURL else { return }

        guard selectedURL.path == usersURL.standardizedFileURL.path else {
            presentUsersAccessSelectionError(expectedURL: usersURL, selectedURL: selectedURL)
            return
        }

        guard let bookmarkData = SecurityScopedAccessController.makeBookmarkData(for: selectedURL) else {
            presentUsersAccessBookmarkError(for: selectedURL)
            return
        }

        var updatedConfiguration = appConfiguration
        updatedConfiguration.access.rootBookmarkData[selectedURL.path] = bookmarkData
        updatedConfiguration.access = securityScopedAccessController.sync(access: updatedConfiguration.access)
        do {
            try configStore.save(updatedConfiguration)
            appConfiguration = updatedConfiguration
        } catch {
            presentConfigurationError(error)
        }
    }

    func presentUsersAccessSelectionError(expectedURL: URL, selectedURL: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("Choose /Users to keep broad file access", "选择 /Users 以保留文件访问权限")
        alert.informativeText = L10n.text("Selected \(selectedURL.path), but Serein needs \(expectedURL.path).", "已选择 \(selectedURL.path)，请改选 \(expectedURL.path)。")
        alert.addButton(withTitle: L10n.text("OK", "好"))
        alert.runModal()
    }

    func presentUsersAccessBookmarkError(for url: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("Unable to keep access to /Users", "无法保留 /Users 的访问权限")
        alert.informativeText = L10n.text("Serein could not create persistent access for \(url.path).", "Serein 无法保留 \(url.path) 的访问权限。")
        alert.addButton(withTitle: L10n.text("OK", "好"))
        alert.runModal()
    }

    @objc
    func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.isLightweightStoreChange == false else { return }
        let change = notification.documentStoreChange
        if change.contains(.annotations) {
            let dirtyURLs = Set(documentStore.sessions.filter(\.isDirty).map(\.url))
            reportedAutoSaveFailureURLs.formIntersection(dirtyURLs)
        }
        if change.contains(.recentFiles) {
            updateRecentFilesMenu()
        }
        refreshManagedMenuState()
    }

    @objc private func highlightPreferencesDidChange() {
        var config = appConfiguration
        config.annotations.highlights = documentStore.appConfiguration.annotations.highlights
        guard config != appConfiguration else { return }
        applyUpdatedConfiguration(config)
    }

    func observeMenuStateChanges() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(highlightPreferencesDidChange),
            name: .highlightPreferencesDidChange, object: documentStore
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handlePDFTextEditingChange(_:)),
            name: .pdfTextEditingDidChange, object: documentStore
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange, object: documentStore
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleWindowDidBecomeKey),
            name: NSWindow.didBecomeKeyNotification, object: nil
        )
    }

    @objc private func handlePDFTextEditingChange(_ notification: Notification) {
        refreshManagedMenuState()
    }

    @objc
    func handleWindowDidBecomeKey(_ notification: Notification) {
        if let reader = controller(for: notification.object as? NSWindow) {
            settingsWindowController?.followReaderWindow(reader)
        }
        refreshMenuShortcuts()
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu.items.first?.action == #selector(selectHighlightColor(_:)) {
            let appearance = mainWindowController?.window?.effectiveAppearance ?? NSApp.effectiveAppearance
            let colors = documentStore.appConfiguration.annotations.highlights.colors
            for (item, color) in zip(menu.items, colors) {
                item.image = .colorDot(NightModeStyle.highlightColor(for: color, appearance: appearance), size: 16)
            }
        }
        if menu === menus.windowMenu || menu === menus.moveCurrentPDFToWindowMenu {
            rebuildMoveCurrentPDFToWindowMenu()
        }
        if menu === menus.openWithMenu {
            rebuildOpenWithMenu()
        }
        menus.openWithItem.isEnabled = currentPublicDocumentSession() != nil
        refreshManagedMenuState(in: menu)
    }

    func shortcutHandlerMap() -> [ShortcutCommand: ReaderShortcutsController.ShortcutHandler] {
        if let cachedShortcutHandlerMap {
            return cachedShortcutHandlerMap
        }
        var map: [ShortcutCommand: ReaderShortcutsController.ShortcutHandler] = [
            .openPDF: { [weak self] in self?.openDocument(nil) },
            .findInDocument: { [weak self] in self?.findInCurrentDocument(nil) },
            .exportHighlights: { [weak self] in self?.exportHighlights(nil) },
            .exportAllOpenHighlights: { [weak self] in self?.exportAllOpenHighlights(nil) },
            .openPDFToolsSettings: { [weak self] in self?.openSettingsWindow(nil, selecting: .tools) },
            .addComment: { [weak self] in self?.addOrEditComment(nil) },
            .exitHighlightMode: { [weak self] in self?.exitHighlightMode(nil) },
            .toggleNightMode: { [weak self] in self?.toggleNightMode(nil) },
            .toggleReadingFocus: { [weak self] in self?.toggleReadingFocusModeAction(nil) },
            .adjustReadingFocus: { [weak self] in self?.showReadingFocusControlsAction(nil) },
            .toggleGlobalHorizontalPanLock: { [weak self] in self?.toggleGlobalHorizontalPanLockAction(nil) },
            .toggleSeamlessPages: { [weak self] in self?.toggleSeamlessPagesAction(nil) },
            .toggleHorizontalPanLock: { [weak self] in self?.toggleHorizontalPanLockAction(nil) },
            .switchCurrentTheme: { [weak self] in self?.switchCurrentTheme(nil) },
            .openLibraryPDF: { [weak self] in self?.showLibraryPalette(nil) },
            .refreshLibraryIndex: { [weak self] in self?.refreshLibraryIndex(nil) },
            .openLibrarySettings: { [weak self] in self?.openLibrarySettings(nil) },
            .openShortcutSettings: { [weak self] in self?.openShortcutSettings(nil) },
            .saveAnnotations: { [weak self] in self?.saveAnnotations(nil) },
            .mergePDFs: { [weak self] in self?.mergePDFs(nil) },
            .organizePages: { [weak self] in self?.organizePages(nil) },
            .editPDF: { [weak self] in self?.editPDF(nil) },
            .exportFixedCopy: { [weak self] in self?.exportFixedCopy(nil) },
            .exportEditableCopy: { [weak self] in self?.exportEditableCopy(nil) },
            .shareDocument: { [weak self] in self?.shareDocument(nil) },
            .printDocument: { [weak self] in self?.printDocument(nil) },
            .exportCleanCopy: { [weak self] in self?.exportCleanCopy(nil) },
            .copyHighlightsMarkdown: { [weak self] in self?.copyHighlightsMarkdown(nil) },
            .copyCurrentPDFPath: { [weak self] in self?.copyCurrentPDFPath(nil) },
            .copyAsLaTeX: { [weak self] in self?.copyAsLaTeX(nil) },
            .copyCurrentPageAsImage: { [weak self] in self?.copyCurrentPageAsImage(nil) },
            .sendContextToCodex: { [weak self] in self?.sendContextToCodex(nil) },
            .sendCurrentPDFToCodex: { [weak self] in self?.sendCurrentPDFToCodex(nil) },
            .removeHighlight: { [weak self] in self?.removeHighlightUnderCursorAction(nil) },
            .toggleLeftSidebar: { [weak self] in self?.toggleLeftSidebar(nil) },
            .toggleRightSidebar: { [weak self] in self?.toggleRightSidebar(nil) },
            .useSidebarTabs: { [weak self] in self?.useSidebarTabs(nil) },
            .useTitlebarTabs: { [weak self] in self?.useTitlebarTabs(nil) },
            .closeCurrentTab: { [weak self] in self?.closeCurrentTab(nil) },
            .closeCurrentWindow: { [weak self] in self?.closeCurrentWindow(nil) },
            .previousTab: { [weak self] in self?.activatePreviousTab(nil) },
            .nextTab: { [weak self] in self?.activateNextTab(nil) },
            .showAllTabs: { [weak self] in self?.showAllTabs(nil) },
            .toggleContinuousReading: { [weak self] in self?.toggleContinuousReading(nil) },
            .fitHeight: { [weak self] in self?.fitReaderToHeight(nil) },
            .fitWidth: { [weak self] in self?.fitReaderToWidth(nil) },
            .fitTextWidth: { [weak self] in self?.fitReaderToTextWidth(nil) },
            .zoomIn: { [weak self] in self?.zoomInReader(nil) },
            .zoomOut: { [weak self] in self?.zoomOutReader(nil) },
            .singlePage: { [weak self] in self?.useSinglePage(nil) },
            .singlePageContinuous: { [weak self] in self?.useSinglePageContinuous(nil) },
            .twoUp: { [weak self] in self?.useTwoUp(nil) },
            .twoUpContinuous: { [weak self] in self?.useTwoUpContinuous(nil) },
            .book: { [weak self] in self?.useBook(nil) },
            .bookContinuous: { [weak self] in self?.useBookContinuous(nil) },
            .toggleDisplayModeContinuity: { [weak self] in self?.toggleDisplayModeContinuity(nil) },
            .pageDown: { [weak self] in self?.goToNextPageAction(nil) },
            .pageUp: { [weak self] in self?.goToPreviousPageAction(nil) },
            .halfPageDown: { [weak self] in self?.scrollHalfPageDownAction(nil) },
            .halfPageUp: { [weak self] in self?.scrollHalfPageUpAction(nil) },
            .goToFirstPage: { [weak self] in self?.goToFirstPageAction(nil) },
            .goToLastPage: { [weak self] in self?.goToLastPageAction(nil) },
            .navigateBack: { [weak self] in self?.navigateBackAction(nil) },
            .navigateForward: { [weak self] in self?.navigateForwardAction(nil) },
            .findAllOpen: { [weak self] in self?.findInAllOpenDocuments(nil) },
            .findNextMatch: { [weak self] in self?.findNextMatchAction(nil) },
            .findPreviousMatch: { [weak self] in self?.findPreviousMatchAction(nil) },
            .gotoPage: { [weak self] in self?.beginPageJump(nil) },
            .showRecentFilesPalette: { [weak self] in self?.showRecentFilesPalette(nil) },
            .translateSelection: { [weak self] in self?.translateSelection(nil) },
            .quickOutline: { [weak self] in self?.showQuickOutline(nil) },
            .splitCurrentPDFRight: { [weak self] in self?.splitCurrentPDFRight(nil) },
            .splitCurrentPDFDown: { [weak self] in self?.splitCurrentPDFDown(nil) },
            .focusPaneLeft: { [weak self] in self?.focusPaneLeft(nil) },
            .focusPaneDown: { [weak self] in self?.focusPaneDown(nil) },
            .focusPaneUp: { [weak self] in self?.focusPaneUp(nil) },
            .focusPaneRight: { [weak self] in self?.focusPaneRight(nil) },
            .swapPaneLeft: { [weak self] in self?.swapPaneLeft(nil) },
            .swapPaneDown: { [weak self] in self?.swapPaneDown(nil) },
            .swapPaneUp: { [weak self] in self?.swapPaneUp(nil) },
            .swapPaneRight: { [weak self] in self?.swapPaneRight(nil) },
            .togglePaneZoom: { [weak self] in self?.togglePaneZoom(nil) },
            .openContainingFolder: { [weak self] in self?.openContainingFolder(nil) },
            .reopenLastClosed: { [weak self] in self?.reopenLastClosed(nil) },
            .newBlankTab: { [weak self] in self?.newBlankTab(nil) },
            .newWindow: { [weak self] in self?.newWindow(nil) },
            .mergeAllWindows: { [weak self] in self?.mergeAllWindows(nil) },
            .moveCurrentPDFToNewWindow: { [weak self] in self?.moveCurrentPDFToNewWindow(nil) },
            .toggleAllPagesOverview: { [weak self] in self?.toggleAllPagesOverview(nil) },
            .toggleDemoMode: { [weak self] in self?.toggleDemoModeAction(nil) },
            .toggleImmersiveMode: { [weak self] in self?.toggleImmersiveModeAction(nil) },
            .toggleReaderSplit: { [weak self] in self?.toggleReaderSplitAction(nil) },
            .toggleRightSidebarMode: { [weak self] in self?.toggleRightSidebarModeAction(nil) },
            .undoLastHighlight: { [weak self] in self?.undoLastHighlightAction(nil) },
            .redoLastHighlight: { [weak self] in self?.redoLastHighlightAction(nil) },
        ]
        for command in ShortcutCommand.highlightColors {
            map[command] = { [weak self] in self?.performAnnotationCommand(command) }
        }
        for command in ShortcutCommand.allCases where command.contextTarget != nil {
            map[command] = { [weak self] in self?.performContextCommand(command) }
        }
        for command in CommandSurface.toolbarMenu.commands {
            map[command] = { [weak self] in self?.configureToolbar(command) }
        }
        for command in ShortcutCommand.allCases where command.annotationMarkupType != nil {
            map[command] = { [weak self] in self?.applyAnnotationCommand(command) }
        }
        for command in ShortcutCommand.allCases where command.pdfTool != nil {
            map[command] = { [weak self] in self?.mainWindowController?.editPDF(with: command.pdfTool) }
        }
        cachedShortcutHandlerMap = map
        return map
    }

    func makeWindowController(windowID: UUID) -> MainWindowController {
        if let existing = mainWindowControllers[windowID] {
            return existing
        }

        let controller = MainWindowController(documentStore: documentStore, windowID: windowID)
        controller.refreshThemeAppearance()
        controller.shouldCloseHandler = { [weak self] controller in
            self?.handleWindowShouldClose(controller) ?? true
        }
        controller.didCloseHandler = { [weak self] controller in
            self?.handleWindowDidClose(controller)
        }
        controller.onWindowActivationRequested = { [weak self] windowID in
            self?.bringWindowToFront(windowID)
        }
        (controller.window as? ReaderShortcutWindow)?.onShortcutSequence = { [weak self] command in
            guard let self else { return }
            self.withCommandWindowContext(windowID) {
                self.shortcutHandlerMap()[command]?()
            }
        }
        controller.installPlainShortcutHandler { [weak self] event, window in
            guard let self,
                  let readerShortcutsController = self.readerShortcutsController else { return false }
            return readerShortcutsController.handleShortcutEvent(for: event, in: window)
        }
        controller.installReaderInteraction { [weak self] reader in
            reader.onOpenURLsRequested = { [weak self] urls in
                self?.openDroppedDocuments(urls, preferredWindowID: windowID)
            }
            reader.blankPage.onAction = { [weak self, weak reader] action in
                guard let self, let reader else { return }
                reader.onFocusRequested?()
                self.withCommandWindowContext(windowID) {
                    switch action {
                    case .open: self.openDocument(nil)
                    case .recent: self.showRecentFilesPalette(nil)
                    case .file(let url): self.openRecentDocuments([url], preferredWindowID: windowID)
                    }
                }
            }
        }
        controller.installCodexShareHandlers(
            selectionHandler: { [weak self] text, _ in
                self?.openTextInCodex(text)
            },
            pageImageHandler: { [weak self] image, pageNumber, windowID in
                self?.openPageImageInCodex(image, pageNumber: pageNumber, windowID: windowID)
            }
        )
        controller.installOpenWithMenuProvider { [weak self] sessionID, windowID in
            self?.makeOpenWithMenu(for: sessionID, in: windowID)
        }
        controller.installRevealInFinderHandler { [weak self] sessionID, windowID in
            self?.revealPDFInFinder(for: sessionID, in: windowID)
        }
        mainWindowControllers[windowID] = controller
        return controller
    }

    func currentWindowController() -> MainWindowController? {
        if let commandWindowContext {
            return commandWindowContext.windowID.flatMap { mainWindowControllers[$0] }
        }
        if let keyWindow = NSApp.keyWindow,
           let controller = controller(for: keyWindow) {
            return controller
        }
        if let mainWindow = NSApp.mainWindow,
           let controller = controller(for: mainWindow) {
            return controller
        }
        return NSApp.orderedWindows.lazy.compactMap { self.controller(for: $0) }.first
    }

    func withCommandWindowContext<Result>(
        _ windowID: UUID?,
        perform action: () -> Result
    ) -> Result {
        let previousContext = commandWindowContext
        commandWindowContext = CommandWindowContext(windowID: windowID)
        defer { commandWindowContext = previousContext }
        return action()
    }

    func controller(for window: NSWindow?) -> MainWindowController? {
        guard let controller = window?.windowController as? MainWindowController,
              mainWindowControllers[controller.windowID] === controller else { return nil }
        return controller
    }

    func handleWindowShouldClose(_ controller: MainWindowController) -> Bool {
        controller.flushPendingReadingPositions()
        controller.flushWindowFrame()
        let isLastWindow = mainWindowControllers.count <= 1
        if isLastWindow {
            return controller.prepareForApplicationTermination()
        }
        guard controller.prepareForWindowClosure() else { return false }
        documentStore.closeWindow(id: controller.windowID)
        return true
    }

    func handleWindowDidClose(_ controller: MainWindowController) {
        mainWindowControllers.removeValue(forKey: controller.windowID)
        if settingsWindowController?.readerWindowID == controller.windowID {
            settingsWindowController?.followReaderWindow(currentWindowController())
        }
    }

    func bringWindowToFront(_ windowID: UUID?) {
        guard let windowID else { return }
        let controller = makeWindowController(windowID: windowID)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    @objc
    func openDocument(_ sender: Any?) {
        mainWindowController?.hideFindBar()
        let targetWindowID = mainWindowController?.windowID ?? documentStore.defaultWindowID
        presentOpenPanel(preferredWindowID: targetWindowID)
    }

    func presentOpenPanel(preferredWindowID targetWindowID: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .epub]
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.message = L10n.text("Open PDF or EPUB files, or choose a folder.", "打开 PDF 或 EPUB 文件，或选择文件夹。")

        guard panel.runModal() == .OK else { return }

        do {
            let frontWindowID = try openResolvedDocumentURLs(panel.urls, in: targetWindowID)
            bringWindowToFront(frontWindowID)
        } catch {
            presentOpenError(error)
        }
    }

    @objc
    func closeCurrentTab(_ sender: Any?) {
        if commandWindowContext == nil,
           let keyWindow = NSApp.keyWindow,
           controller(for: keyWindow) == nil {
            keyWindow.performClose(sender)
            return
        }
        guard let controller = mainWindowController else { return }
        if documentStore.activeSession(in: controller.windowID) == nil {
            controller.window?.performClose(sender)
            return
        }
        controller.requestCloseActiveSession()
    }

    @objc
    func closeCurrentWindow(_ sender: Any?) {
        if let commandWindowContext {
            if let windowID = commandWindowContext.windowID {
                mainWindowControllers[windowID]?.window?.performClose(sender)
            } else {
                NSApp.keyWindow?.performClose(sender)
            }
            return
        }
        if let keyWindow = NSApp.keyWindow {
            keyWindow.performClose(sender)
            return
        }
        mainWindowController?.window?.performClose(sender)
    }

    @objc
    func activatePreviousTab(_ sender: Any?) {
        guard let controller = mainWindowController else { return }
        documentStore.activatePreviousSession(in: controller.windowID)
    }

    @objc
    func activateNextTab(_ sender: Any?) {
        guard let controller = mainWindowController else { return }
        documentStore.activateNextSession(in: controller.windowID)
    }

    @objc
    func useSidebarTabs(_ sender: Any?) {
        guard let controller = mainWindowController else { return }
        controller.chooseTabPresentationMode(.verticalSidebar)
    }

    @objc
    func useTitlebarTabs(_ sender: Any?) {
        guard let controller = mainWindowController else { return }
        controller.chooseTabPresentationMode(.horizontalTitlebar)
    }

    @objc
    func newBlankTab(_ sender: Any?) {
        let controller: MainWindowController
        if let currentController = mainWindowController {
            controller = currentController
        } else {
            let windowID = documentStore.defaultWindowID
            controller = makeWindowController(windowID: windowID)
            controller.showWindow(sender)
        }

        controller.hideFindBar()
        documentStore.newBlankTab(in: controller.windowID)
        controller.window?.makeKeyAndOrderFront(sender)
    }

    @objc
    func newWindow(_ sender: Any?) {
        let sourceWindowID = mainWindowController?.windowID
        let windowID = documentStore.createWindow(copyingFrom: sourceWindowID)
        let controller = makeWindowController(windowID: windowID)
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
    }

    @objc
    func mergeAllWindows(_ sender: Any?) {
        guard let targetController = mainWindowController else { return }
        let closingControllers = mainWindowControllers.values.filter { $0.windowID != targetController.windowID }
        guard closingControllers.isEmpty == false else { return }

        closingControllers.forEach { $0.flushPendingReadingPositions() }
        documentStore.mergeAllWindows(into: targetController.windowID)
        for controller in closingControllers {
            controller.window?.performClose(sender)
        }
        targetController.window?.makeKeyAndOrderFront(sender)
    }

    @objc
    func moveCurrentPDFToNewWindow(_ sender: Any?) {
        guard let sourceController = mainWindowController else { return }
        sourceController.flushPendingReadingPositions()
        guard let windowID = documentStore.moveActiveSessionToNewWindow(from: sourceController.windowID) else { return }
        let controller = makeWindowController(windowID: windowID)
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
    }

    @objc
    func moveCurrentPDFToExistingWindow(_ sender: NSMenuItem) {
        guard let destinationWindowIDString = sender.representedObject as? String,
              let destinationWindowID = UUID(uuidString: destinationWindowIDString),
              let sourceController = mainWindowController,
              let session = documentStore.activeSession(in: sourceController.windowID),
              session.isBlank == false else { return }
        sourceController.flushPendingReadingPositions()
        guard documentStore.moveSession(
            session.id,
            from: sourceController.windowID,
            to: destinationWindowID
        ) else { return }
        bringWindowToFront(destinationWindowID)
    }

    @objc func translateSelection(_ sender: Any?) { mainWindowController?.translateSelection() }
    @objc func copyAsLaTeX(_ sender: Any?) { mainWindowController?.copyAsLaTeX() }
    @objc func showQuickOutline(_ sender: Any?) { mainWindowController?.showQuickOutline() }
    @objc func splitCurrentPDFRight(_ sender: Any?) {
        mainWindowController?.showSplitPicker(layout: .sideBySide)
    }
    @objc func splitCurrentPDFDown(_ sender: Any?) {
        mainWindowController?.showSplitPicker(layout: .stacked)
    }
    @objc func focusPaneLeft(_ sender: Any?) { mainWindowController?.focusReaderPane(.left) }
    @objc func focusPaneDown(_ sender: Any?) { mainWindowController?.focusReaderPane(.down) }
    @objc func focusPaneUp(_ sender: Any?) { mainWindowController?.focusReaderPane(.up) }
    @objc func focusPaneRight(_ sender: Any?) { mainWindowController?.focusReaderPane(.right) }
    @objc func swapPaneLeft(_ sender: Any?) { mainWindowController?.swapReaderPane(.left) }
    @objc func swapPaneDown(_ sender: Any?) { mainWindowController?.swapReaderPane(.down) }
    @objc func swapPaneUp(_ sender: Any?) { mainWindowController?.swapReaderPane(.up) }
    @objc func swapPaneRight(_ sender: Any?) { mainWindowController?.swapReaderPane(.right) }
    @objc func togglePaneZoom(_ sender: Any?) { mainWindowController?.toggleReaderPaneZoom() }

    @objc
    func toggleContinuousReading(_ sender: Any?) {
        guard let controller = mainWindowController else { return }
        _ = documentStore.toggleContinuousReadingFromSelection(in: controller.windowID)
    }

    @objc
    func applyAnnotationCommand(_ sender: Any?) {
        let command = (sender as? NSMenuItem)?.representedObject as? ShortcutCommand
            ?? sender as? ShortcutCommand
        guard let type = command?.annotationMarkupType else { return }
        _ = mainWindowController?.triggerAnnotationShortcut(type)
    }

    @objc
    func addOrEditComment(_ sender: Any?) {
        performAnnotationCommand(.addComment)
    }

    @objc
    func exitHighlightMode(_ sender: Any?) {
        _ = mainWindowController?.exitTransientReaderState()
    }

    @objc func organizePages(_ sender: Any?) {
        mainWindowController?.organizePages()
    }

    @objc func editPDF(_ sender: NSMenuItem?) {
        mainWindowController?.editPDF(with: (sender?.representedObject as? ShortcutCommand)?.pdfTool)
    }

    @objc
    func toggleAllPagesOverview(_ sender: Any?) {
        _ = mainWindowController?.toggleAllPagesOverview()
    }

    @objc
    func toggleDemoModeAction(_ sender: Any?) {
        mainWindowController?.toggleDemoMode()
    }

    @objc
    func toggleImmersiveModeAction(_ sender: Any?) {
        mainWindowController?.toggleImmersiveMode()
    }

    @objc
    func toggleReadingFocusModeAction(_ sender: Any?) {
        mainWindowController?.toggleReadingFocusMode()
    }

    @objc
    func toggleGlobalHorizontalPanLockAction(_ sender: Any?) {
        var configuration = appConfiguration
        configuration.reader.globalHorizontalPanLock.toggle()
        guard applyUpdatedConfiguration(configuration) else { return }
        if let controller = mainWindowController,
           let session = documentStore.activeSession(in: controller.windowID) {
            // Switching scope must not leave a second lock underneath the active one.
            documentStore.setHorizontalPanLocked(false, for: session.id)
        }
    }

    @objc
    func toggleSeamlessPagesAction(_ sender: Any?) {
        var configuration = appConfiguration
        configuration.reader.seamlessPages.toggle()
        applyUpdatedConfiguration(configuration)
    }

    @objc
    func toggleHorizontalPanLockAction(_ sender: Any?) {
        guard let controller = mainWindowController,
              let session = documentStore.activeSession(in: controller.windowID),
              session.isPDF, !session.displayMode.usesBookLayout else { return }
        if appConfiguration.reader.globalHorizontalPanLock {
            var configuration = appConfiguration
            configuration.reader.globalHorizontalPanLock = false
            guard applyUpdatedConfiguration(configuration) else { return }
            documentStore.setHorizontalPanLocked(true, for: session.id)
        } else {
            controller.toggleHorizontalPanLock()
        }
    }

    @objc
    func showReadingFocusControlsAction(_ sender: Any?) {
        mainWindowController?.showReadingFocusControls()
    }

    @objc
    func toggleRightSidebarModeAction(_ sender: Any?) {
        mainWindowController?.toggleRightSidebarMode()
    }

    @objc
    func toggleReaderSplitAction(_ sender: Any?) {
        mainWindowController?.exitReaderSplit()
    }

    @objc func selectHighlightColor(_ sender: NSMenuItem) {
        performAnnotationCommand(ShortcutCommand.highlightColors[sender.tag])
    }

    @objc
    func removeHighlightUnderCursorAction(_ sender: Any?) {
        performAnnotationCommand(.removeHighlight)
    }

    @objc
    func undoLastHighlightAction(_ sender: Any?) {
        _ = mainWindowController?.undoLastHighlight()
    }

    @objc
    func redoLastHighlightAction(_ sender: Any?) {
        _ = mainWindowController?.redoLastHighlight()
    }

    @objc
    func toggleLeftSidebar(_ sender: Any?) {
        mainWindowController?.toggleDocumentSidebar()
    }

    @objc
    func toggleRightSidebar(_ sender: Any?) {
        mainWindowController?.toggleRightSidebar()
    }

    @objc
    func toggleNightMode(_ sender: Any?) {
        let currentIsDark = (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        toggleTemporaryAppearanceMode(currentIsDark: currentIsDark)
        applyApplicationAppearance()
    }

    var persistentAppearanceMode: AppearanceMode {
        appConfiguration.appearance.mode
    }

    func toggleTemporaryAppearanceMode(currentIsDark: Bool) {
        temporaryAppearanceMode = temporaryAppearanceMode == nil
            ? appConfiguration.appearance.mode.toggled(currentIsDark: currentIsDark)
            : nil
    }

    @objc
    func switchCurrentTheme(_ sender: Any?) {
        if let themePaletteController {
            themePaletteController.dismiss()
            return
        }
        let parent = mainWindowController?.window ?? NSApp.keyWindow
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let picker = ThemePaletteController(appearance: appConfiguration.appearance, isDark: isDark,
            preview: { [weak self] choice in self?.applyApplicationAppearance(preview: choice) },
            completion: { [weak self] choice in
                guard let self else { return }
                self.themePaletteController = nil
                guard let choice else {
                    self.applyApplicationAppearance()
                    return
                }
                self.saveTheme(choice, wasDark: isDark)
            })
        (picker.window as? CompactPalettePanel)?.usesGlass = appConfiguration.layout.usesGlass
        themePaletteController = picker
        picker.show(relativeTo: parent)
    }

    private func saveTheme(_ choice: ThemeChoice, wasDark: Bool) {
        var updated = appConfiguration
        updated.appearance = choice.applying(to: updated.appearance)
        let previousOverride = temporaryAppearanceMode
        if (choice.mode == .dark) != wasDark {
            if previousOverride != nil {
                temporaryAppearanceMode = nil
            } else if updated.appearance.mode == .system {
                temporaryAppearanceMode = choice.mode
            } else {
                updated.appearance.mode = choice.mode
            }
        }
        if updated == appConfiguration {
            applyApplicationAppearance()
        } else if !applyUpdatedConfiguration(updated) {
            temporaryAppearanceMode = previousOverride
            applyApplicationAppearance()
        }
    }

    @objc
    func fitReaderToWidth(_ sender: Any?) {
        mainWindowController?.fitReaderToWidth()
    }

    @objc
    func fitReaderToTextWidth(_ sender: Any?) {
        mainWindowController?.fitReaderToTextWidth()
    }

    @objc
    func fitReaderToHeight(_ sender: Any?) {
        mainWindowController?.fitReaderToHeight()
    }

    @objc
    func zoomInReader(_ sender: Any?) {
        mainWindowController?.zoomIn()
    }

    @objc
    func zoomOutReader(_ sender: Any?) {
        mainWindowController?.zoomOut()
    }

    @objc
    func goToNextPageAction(_ sender: Any?) {
        mainWindowController?.goToNextPage()
    }

    @objc
    func goToPreviousPageAction(_ sender: Any?) {
        mainWindowController?.goToPreviousPage()
    }

    @objc
    func scrollHalfPageDownAction(_ sender: Any?) {
        mainWindowController?.scrollHalfPageDown()
    }

    @objc
    func scrollHalfPageUpAction(_ sender: Any?) {
        mainWindowController?.scrollHalfPageUp()
    }

    @objc
    func goToFirstPageAction(_ sender: Any?) {
        mainWindowController?.goToFirstPage()
    }

    @objc
    func goToLastPageAction(_ sender: Any?) {
        mainWindowController?.goToLastPage()
    }

    @objc
    func navigateBackAction(_ sender: Any?) {
        mainWindowController?.navigateBack()
    }

    @objc
    func navigateForwardAction(_ sender: Any?) {
        mainWindowController?.navigateForward()
    }

    @objc
    func beginPageJump(_ sender: Any?) {
        mainWindowController?.beginPageJump()
    }

    @objc
    func useSinglePage(_ sender: Any?) {
        setActiveReaderDisplayMode(.singlePage)
    }

    @objc
    func useSinglePageContinuous(_ sender: Any?) {
        setActiveReaderDisplayMode(.singlePageContinuous)
    }

    @objc
    func toggleDisplayModeContinuity(_ sender: Any?) {
        guard let controller = mainWindowController,
              let sessionID = documentStore.activeSessionID(in: controller.windowID) else { return }
        documentStore.toggleDisplayModeContinuity(for: sessionID)
    }

    @objc
    func useTwoUp(_ sender: Any?) {
        setActiveReaderDisplayMode(.twoUp)
    }

    @objc
    func useTwoUpContinuous(_ sender: Any?) {
        setActiveReaderDisplayMode(.twoUpContinuous)
    }

    @objc
    func useBook(_ sender: Any?) {
        setActiveReaderDisplayMode(.book)
    }

    @objc
    func useBookContinuous(_ sender: Any?) {
        setActiveReaderDisplayMode(.bookContinuous)
    }

    @objc
    func saveAnnotations(_ sender: Any?) {
        do {
            try mainWindowController?.saveAnnotations()
        } catch {
            presentSaveError(error)
        }
    }

    func setActiveReaderDisplayMode(_ mode: ReaderDisplayMode) {
        guard let controller = mainWindowController,
              let sessionID = documentStore.activeSessionID(in: controller.windowID) else { return }
        documentStore.setDisplayMode(mode, for: sessionID)
    }

    @objc
    func findInCurrentDocument(_ sender: Any?) {
        guard let controller = mainWindowController,
              documentStore.activeSession(in: controller.windowID) != nil else { return }
        mainWindowController?.showFindBar(scope: .currentDocument)
    }

    @objc
    func findInAllOpenDocuments(_ sender: Any?) {
        guard let controller = mainWindowController,
              documentStore.activeSession(in: controller.windowID) != nil else { return }
        mainWindowController?.showFindBar(scope: .allOpen)
    }

    @objc
    func findNextMatchAction(_ sender: Any?) {
        _ = mainWindowController?.findNextMatch()
    }

    @objc
    func findPreviousMatchAction(_ sender: Any?) {
        _ = mainWindowController?.findPreviousMatch()
    }

    @objc
    func openRecentDocument(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openRecentDocuments([url])
    }

    @objc
    func openContainingFolder(_ sender: Any?) {
        guard let windowID = mainWindowController?.windowID ?? mainWindowControllers.values.first?.windowID,
              let activeSession = documentStore.activeSession(in: windowID),
              activeSession.isBlank == false else { return }
        let activeURL = activeSession.url
        NSWorkspace.shared.activateFileViewerSelecting([activeURL])
    }

    @discardableResult
    func openResolvedDocumentURLs(_ urls: [URL], in targetWindowID: UUID) throws -> UUID? {
        let resolvedURLs = try openDocumentSelectionResolver.resolve(urls)
        return try openOrActivateDocumentURLs(resolvedURLs, in: targetWindowID)
    }

    @discardableResult
    func openOrActivateDocumentURLs(_ urls: [URL], in targetWindowID: UUID) throws -> UUID? {
        guard !urls.isEmpty else { return nil }
        _ = try documentStore.open(documentsAt: urls, in: targetWindowID)
        return targetWindowID
    }

    func openRecentDocuments(_ urls: [URL], preferredWindowID: UUID? = nil) {
        openDocuments(urls, preferredWindowID: preferredWindowID, open: openOrActivateDocumentURLs)
    }

    func openDroppedDocuments(_ urls: [URL], preferredWindowID: UUID? = nil) {
        openDocuments(urls, preferredWindowID: preferredWindowID, open: openResolvedDocumentURLs)
    }

    func openDocuments(
        _ urls: [URL],
        preferredWindowID: UUID?,
        open: ([URL], UUID) throws -> UUID?
    ) {
        guard urls.isEmpty == false else { return }
        mainWindowController?.hideFindBar()
        let targetWindowID = preferredWindowID
            .flatMap { documentStore.windowWorkspace(for: $0)?.id }
            ?? mainWindowController?.windowID
            ?? documentStore.defaultWindowID

        do {
            let frontWindowID = try open(urls, targetWindowID)
            bringWindowToFront(frontWindowID)
        } catch {
            presentOpenError(error)
        }
    }

    @objc
    func reopenLastClosed(_ sender: Any?) {
        guard let controller = mainWindowController,
              let url = documentStore.popRecentlyClosed(in: controller.windowID) else { return }
        controller.hideFindBar()
        do {
            let frontWindowID = try openOrActivateDocumentURLs([url], in: controller.windowID)
            bringWindowToFront(frontWindowID)
        } catch {
            presentOpenError(error)
        }
    }

    @objc
    func openSettingsWindow(_ sender: Any?) {
        openSettingsWindow(sender, selecting: nil)
    }

    @objc
    func checkForUpdates(_ sender: Any?) {
        appUpdateCoordinator?.checkForUpdatesFromMenu(sender)
    }

    @objc
    func openLibrarySettings(_ sender: Any?) {
        openSettingsWindow(sender, selecting: .library)
    }

    @objc
    func openShortcutSettings(_ sender: Any?) {
        openSettingsWindow(sender, selecting: .shortcuts)
    }

    func openSettingsWindow(_ sender: Any?, selecting page: SettingsPage?) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                configuration: appConfiguration,
                documentStore: documentStore,
                onConfigurationChanged: { [weak self] configuration in
                    self?.applyUpdatedConfiguration(configuration)
                }
            )
        }

        settingsWindowController?.followReaderWindow(mainWindowController)
        settingsWindowController?.sync(configuration: appConfiguration)
        if let page {
            settingsWindowController?.selectPage(page)
        }
        settingsWindowController?.window?.appearance = (temporaryAppearanceMode ?? appConfiguration.appearance.mode).appAppearance
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @discardableResult
    func applyUpdatedConfiguration(_ configuration: AppConfiguration) -> Bool {
        guard let configStore else { return false }
        let previousConfiguration = appConfiguration
        var newConfiguration = configuration
        let libraryFoldersChanged = previousConfiguration.library.folderURLs != newConfiguration.library.folderURLs
        let appearanceModeChanged = previousConfiguration.appearance.mode != newConfiguration.appearance.mode
        let onlyHighlights = configuration.onlyChangesHighlights(from: previousConfiguration)
        if !onlyHighlights {
            newConfiguration.access = securityScopedAccessController.sync(access: newConfiguration.access)
        }

        do {
            try configStore.save(newConfiguration)
            appConfiguration = newConfiguration
            if previousConfiguration.language != newConfiguration.language {
                applyLanguage(newConfiguration.language)
            }
            if appearanceModeChanged {
                temporaryAppearanceMode = nil
            }
            documentStore.updateAppConfiguration(newConfiguration)
            if !onlyHighlights {
                applyApplicationAppearance()
                refreshMenuShortcuts()
            }
            settingsWindowController?.sync(configuration: newConfiguration)
            if libraryFoldersChanged {
                libraryPaletteController?.invalidateCatalogCache(
                    folderURLs: newConfiguration.library.folderURLs
                )
            }
            return true
        } catch {
            appConfiguration = previousConfiguration
            documentStore.updateAppConfiguration(previousConfiguration)
            applyApplicationAppearance()
            refreshMenuShortcuts()
            settingsWindowController?.sync(configuration: previousConfiguration)
            presentConfigurationSaveError(error)
            return false
        }
    }

    func applyLanguage(_ language: AppLanguage) {
        L10n.configure(language)
        appUpdateCoordinator?.prompt?.refreshLanguage()
        menus = LocalizedMenus()
        installMainMenu()
        displayedRecentDocumentURLs = nil
        updateRecentFilesMenu()
        // Palettes are created on demand and keep localized headings and placeholders.
        commandPaletteController?.dismiss(restoreParent: false)
        recentFilesPaletteController?.close()
        commandPaletteController = nil
        recentFilesPaletteController = nil
        libraryPaletteController = nil
        openTabsPaletteController = nil
        mainWindowControllers.values.forEach { $0.refreshLanguage() }
    }

    func applyApplicationAppearance(preview: ThemeChoice? = nil) {
        let appearance = preview?.applying(to: appConfiguration.appearance) ?? appConfiguration.appearance
        ThemeManager.shared.apply(
            light: appearance.lightTheme,
            dark: appearance.darkTheme,
            lightBackground: appearance.lightBackground,
            darkBackground: appearance.darkBackground
        )
        let effectiveMode = preview?.mode ?? temporaryAppearanceMode ?? appearance.mode
        NSApp.appearance = effectiveMode.appAppearance
        mainWindowControllers.values.forEach { $0.refreshThemeAppearance() }
        settingsWindowController?.window?.appearance = effectiveMode.appAppearance
        settingsWindowController?.refreshChromeColors()
        appUpdateCoordinator?.refreshTheme(
            appearance: effectiveMode.appAppearance,
            usesGlass: appConfiguration.layout.usesGlass
        )
        refreshPalettes()
    }

    func refreshThemeChromeIfFollowingSystem() {
        guard themePaletteController == nil, temporaryAppearanceMode == nil,
              appConfiguration.appearance.mode == .system else { return }
        mainWindowControllers.values.forEach { $0.refreshThemeAppearance() }
        settingsWindowController?.window?.appearance = nil
        settingsWindowController?.refreshChromeColors()
        appUpdateCoordinator?.refreshTheme(
            appearance: nil,
            usesGlass: appConfiguration.layout.usesGlass
        )
        refreshPalettes()
    }

    private func refreshPalettes() {
        let palettes: [NSWindowController?] = [
            themePaletteController, commandPaletteController, recentFilesPaletteController, libraryPaletteController,
        ]
        for controller in palettes {
            (controller?.window as? CompactPalettePanel)?.usesGlass = appConfiguration.layout.usesGlass
        }
        themePaletteController?.refreshChromeColors()
        commandPaletteController?.refreshChromeColors()
        recentFilesPaletteController?.refreshChromeColors()
        libraryPaletteController?.refreshChromeColors()
        openTabsPaletteController?.usesGlass = appConfiguration.layout.usesGlass
        openTabsPaletteController?.refreshChromeColors()
    }

}
