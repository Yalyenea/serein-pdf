import AppKit
import QuartzCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private struct WindowChromeState: Equatable {
        let paneStyle: AppConfiguration.PaneStyle
        let usesGlass: Bool
        let arrangement: SidebarArrangement
        let tabPresentationMode: TabPresentationMode
        let isTabsPaneVisible: Bool
        let isRightSidebarVisible: Bool
        let hidesTitlebarTabs: Bool
        let isDemoModeEnabled: Bool
        let isOverviewPresentationActive: Bool
        let hasTabs: Bool
    }

    private struct WindowTitleState: Equatable {
        let title: String
        let representedURL: URL?
    }

    private struct TabSnapshot {
        let frame: NSRect
        let image: NSImage
        var isComposited = false
    }

    private struct TabTransfer {
        let targetMode: TabPresentationMode
        let panel: NSPanel
        let sources: [String: TabSnapshot]
        var cells: [String: (view: NSView, image: NSImageView)]
        let backdrop: NSImageView
        var targets: [String: TabSnapshot] = [:]
        var isAnimating = false
    }

    static let defaultContentSize = NSSize(width: 1480, height: 960)
    static let minimumWindowSize = NSSize(width: 560, height: 360)

    let documentStore: DocumentStore
    let windowID: UUID
    let splitViewController: SplitViewController
    private lazy var titlebar = ReaderTitlebarView(
        owner: self,
        tabs: splitViewController.titlebarTabsController,
        sidebar: splitViewController.rightSidebarViewController
    )
    private var allowsTerminationWithoutPrompt = false
    private var isTransitioningFullScreen = false
    private var demoModeSnapshot: DemoModeSnapshot?
    private var immersiveModeSnapshot: ImmersiveModeSnapshot?
    private var hidesTitlebarTabs = false
    private var appliedWindowChromeState: WindowChromeState?
    private var appliedWindowTitleState: WindowTitleState?
    private var readerInteractionInstallers: [(ReaderViewController) -> Void] = []
    private var tabTransfer: TabTransfer?
    var shouldCloseHandler: ((MainWindowController) -> Bool)?
    var didCloseHandler: ((MainWindowController) -> Void)?
    var onWindowActivationRequested: ((UUID) -> Void)?

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        splitViewController = SplitViewController(documentStore: documentStore, windowID: windowID)
        let window = ReaderShortcutWindow(contentViewController: splitViewController)

        window.title = "Serein"
        window.contentMinSize = Self.minimumWindowSize
        window.minFullScreenContentSize = Self.minimumWindowSize
        window.styleMask.insert(.resizable)
        window.styleMask.insert(.fullSizeContentView)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.collectionBehavior.insert(.fullScreenAllowsTiling)
        window.tabbingMode = .disallowed
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = SplitViewController.splitBackgroundColor
        window.isReleasedWhenClosed = false
        window.isRestorable = false

        // Apply geometry after styleMask/titlebar configuration so frame coordinates match final chrome.
        let restoredFrame = documentStore.windowFrame(in: windowID).flatMap {
            Self.resolvedWindowFrame(
                for: $0,
                availableVisibleFrames: NSScreen.screens.map(\.visibleFrame),
                primaryVisibleFrame: NSScreen.main?.visibleFrame
            )
        }
        if let restoredFrame {
            window.setFrame(restoredFrame, display: false)
        } else {
            window.setContentSize(Self.defaultInitialContentSize(for: NSScreen.main?.visibleFrame))
            window.center()
        }

        super.init(window: window)

        splitViewController.onReaderControllersDidChange = { [weak self] in
            guard let self else { return }
            for reader in self.splitViewController.readerWorkspaceViewController.allReaderViewControllers {
                self.readerInteractionInstallers.forEach { $0(reader) }
            }
        }
        splitViewController.readerWorkspaceViewController.onOverviewPresentationDidChange = { [weak self] in
            self?.applyWindowChromeState()
            self?.splitViewController.updateOverviewLayout()
        }
        splitViewController.onWillAnimateSidebarChange = { [weak self] in
            self?.beginTabTransferIfNeeded() ?? false
        }
        splitViewController.onDidApplyChromeLayout = { [weak self] in
            self?.titlebar.updateLayout()
            self?.startTabTransferIfReady()
        }

        window.numberedTabShortcutHandler = { [weak self] oneBasedIndex in
            self?.activateNumberedTab(oneBasedIndex)
        }
        window.presentationShortcutHandler = { [weak self] event in
            self?.handlePresentationShortcut(event) ?? false
        }
        window.pdfEditingKeyHandler = { [weak self] event in
            self?.pdfEditor?.handleKeyEvent(event) ?? false
        }
        window.overviewKeyHandler = { [weak self] event in
            guard let self, self.isAllPagesOverviewActive,
                  ReaderShortcutsController.shouldHandlePlainShortcut(for: self.window?.firstResponder) else { return false }
            return self.splitViewController.readerViewController.overviewGridView.handleKeyEvent(event)
        }
        window.blankPageKeyHandler = { [weak self] event in
            guard let self,
                  ReaderShortcutsController.shouldHandlePlainShortcut(for: self.window?.firstResponder) else { return false }
            return self.splitViewController.readerViewController.blankPage.handleKeyEvent(event)
        }
        window.delegate = self
        configureTitlebarChrome()
        splitViewController.onSplitGeometryChanged = { [weak self] in self?.titlebar.updateLayout() }
        shouldCascadeWindows = restoredFrame == nil
        splitViewController.verticalTabsViewController.onCloseSessionRequested = { [weak self] sessionID in
            self?.requestCloseSession(sessionID)
        }
        splitViewController.titlebarTabsController.onCloseSessionRequested = { [weak self] sessionID in
            self?.requestCloseSession(sessionID)
        }
        let activateWindow: (UUID) -> Void = { [weak self] windowID in
            self?.onWindowActivationRequested?(windowID)
        }
        splitViewController.verticalTabsViewController.onWindowActivationRequested = activateWindow
        splitViewController.titlebarTabsController.onWindowActivationRequested = activateWindow
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        refreshThemeAppearance()
        applyWindowChromeState()
        refreshWindowTitle()
    }

    convenience init(documentStore: DocumentStore) {
        self.init(documentStore: documentStore, windowID: documentStore.defaultWindowID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        titlebar.updateLayout()
        refreshThemeAppearance()
        applyWindowChromeState()
        refreshWindowTitle()
        recordWindowFrameIfEligible()
    }

    func flushWindowFrame() {
        recordWindowFrameIfEligible()
    }

    static func defaultInitialContentSize(for visibleFrame: NSRect?) -> NSSize {
        guard let visibleFrame,
              visibleFrame.width > 0,
              visibleFrame.height > 0 else {
            return defaultContentSize
        }
        // Keep the first-launch window comfortably inside laptop screens instead of filling them.
        let fittedWidth = min(defaultContentSize.width, floor(visibleFrame.width * 0.85))
        let fittedHeight = min(defaultContentSize.height, floor(visibleFrame.height * 0.88))
        return NSSize(
            width: min(max(fittedWidth, minimumWindowSize.width), visibleFrame.width),
            height: min(max(fittedHeight, minimumWindowSize.height), visibleFrame.height)
        )
    }

    static func resolvedWindowFrame(
        for saved: WindowFrame,
        availableVisibleFrames: [NSRect],
        primaryVisibleFrame: NSRect?,
        minimumSize: NSSize = minimumWindowSize
    ) -> NSRect? {
        guard saved.isValid else { return nil }
        let width = max(saved.width, minimumSize.width)
        let height = max(saved.height, minimumSize.height)
        let candidate = NSRect(x: saved.x, y: saved.y, width: width, height: height)

        guard !availableVisibleFrames.isEmpty else {
            return candidate
        }

        // Prefer the display containing most of the saved frame; fall back to primary if disconnected.
        let targetVisibleFrame = availableVisibleFrames
            .compactMap { screenFrame -> (NSRect, CGFloat)? in
                let overlap = candidate.intersection(screenFrame)
                guard !overlap.isNull else { return nil }
                let area = overlap.width * overlap.height
                return area > 0 ? (screenFrame, area) : nil
            }
            .max { $0.1 < $1.1 }?.0
            ?? primaryVisibleFrame
            ?? availableVisibleFrames[0]

        let clampedWidth = min(width, targetVisibleFrame.width)
        let clampedHeight = min(height, targetVisibleFrame.height)
        let maxX = max(targetVisibleFrame.minX, targetVisibleFrame.maxX - clampedWidth)
        let maxY = max(targetVisibleFrame.minY, targetVisibleFrame.maxY - clampedHeight)
        let clampedX = min(max(saved.x, targetVisibleFrame.minX), maxX)
        let clampedY = min(max(saved.y, targetVisibleFrame.minY), maxY)
        return NSRect(x: clampedX, y: clampedY, width: clampedWidth, height: clampedHeight)
    }

    private func recordWindowFrameIfEligible() {
        guard let window,
              !isTransitioningFullScreen,
              !window.styleMask.contains(.fullScreen),
              !window.isMiniaturized else { return }
        documentStore.updateWindowFrame(WindowFrame(window.frame), in: windowID)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        let invalidatesTabViews = !notification.isOnlySidebarVisibilityChange
            && !notification.documentStoreChange.intersection([.content, .tabs, .annotations, .appearance]).isEmpty
        if let tabTransfer,
           invalidatesTabViews
            || tabTransfer.targetMode != documentStore.tabPresentationMode(in: windowID)
            || (tabTransfer.targetMode == .verticalSidebar && !documentStore.isLeftSidebarVisible(in: windowID)) {
            cancelTabTransfer()
        }
        guard notification.isOnlySidebarChromeChange == false else {
            applyWindowChromeState()
            return
        }
        guard notification.isOnlyReadingPositionChange == false else { return }
        let change = notification.documentStoreChange
        if change.intersection([.content, .tabs, .appearance, .sidebarVisibility]).isEmpty == false {
            applyWindowChromeState()
        }
        if change.intersection([.content, .tabs]).isEmpty == false {
            refreshWindowTitle()
        }
    }

    private func configureTitlebarChrome() {
        guard let window else { return }
        // The native titlebar alone fits the controls. An empty toolbar reserves another 8–20 pt.
        window.toolbarStyle = .unifiedCompact
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .top
        accessory.view = titlebar
        window.addTitlebarAccessoryViewController(accessory)
    }

    func hoverDocumentButton(_ button: NSButton, hovered: Bool) {
        let preview = splitViewController.documentPreview
        if hovered {
            preview.hover(button, in: splitViewController)
        } else {
            preview.scheduleDismissal()
        }
    }

    func hideDocumentPreview() {
        splitViewController.documentPreview.dismiss()
    }

    func topControlsInset(for reader: NSView) -> CGFloat {
        guard let window, !titlebar.isHidden, !window.styleMask.contains(.fullScreen) else { return 0 }
        let pane = reader.convert(reader.bounds, to: nil)
        let buttons = titlebar.sidebarButtons + [window.standardWindowButton(.closeButton)].compactMap { $0 }
        var inset: CGFloat = 0
        for button in buttons where !button.isHiddenOrHasHiddenAncestor && button.window === window {
            let frame = button.convert(button.bounds, to: nil)
            if frame.intersects(pane) { inset = max(inset, pane.maxY - frame.minY) }
        }
        return inset
    }

    @objc
    func toggleDocumentSidebar() {
        documentStore.setLeftSidebarVisible(!documentStore.isLeftSidebarVisible(in: windowID), in: windowID)
    }

    @objc
    func toggleRightSidebar() {
        documentStore.setRightSidebarVisible(!documentStore.isRightSidebarVisible(in: windowID), in: windowID)
    }

    func chooseTabPresentationMode(_ mode: TabPresentationMode) {
        documentStore.setTabPresentationMode(mode, in: windowID)
        // Immersive mode can hide the already-selected titlebar placement.
        guard mode == .horizontalTitlebar, hidesTitlebarTabs, !isDemoModeEnabled else { return }
        hidesTitlebarTabs = false
        applyWindowChromeState()
    }

    private func refreshSidebarToggles(_ state: WindowChromeState) {
        titlebar.updateToggles(
            mode: state.tabPresentationMode,
            leftVisible: state.isTabsPaneVisible,
            rightVisible: state.isRightSidebarVisible,
            overview: state.isOverviewPresentationActive
        )
    }

    private func applyWindowChromeState() {
        let tabsPaneVisible = documentStore.isLeftSidebarVisible(in: windowID)
        let tabPresentationMode = documentStore.tabPresentationMode(in: windowID)
        let hasTabs = documentStore.sessionCount(in: windowID) > 0
        let changedTabPresentation = appliedWindowChromeState.map {
            $0.tabPresentationMode != tabPresentationMode
        } ?? false
        if changedTabPresentation || tabsPaneVisible || !hasTabs {
            hidesTitlebarTabs = false
        }
        let layout = documentStore.appConfiguration.layout
        let hidesChrome = !hasTabs || isDemoModeEnabled || isImmersiveModeEnabled
        let state = WindowChromeState(
            paneStyle: hidesChrome ? .compact : layout.paneStyle,
            usesGlass: !hidesChrome && layout.usesGlass,
            arrangement: SidebarArrangement(store: documentStore, windowID: windowID),
            tabPresentationMode: tabPresentationMode,
            isTabsPaneVisible: tabsPaneVisible,
            isRightSidebarVisible: documentStore.isRightSidebarVisible(in: windowID),
            hidesTitlebarTabs: hidesTitlebarTabs,
            isDemoModeEnabled: isDemoModeEnabled,
            isOverviewPresentationActive: splitViewController.readerWorkspaceViewController.isOverviewPresentationActive,
            hasTabs: hasTabs
        )
        guard appliedWindowChromeState != state else { return }
        if changedTabPresentation, tabTransfer == nil { beginTabTransferIfNeeded() }
        appliedWindowChromeState = state
        refreshSidebarToggles(state)
        let shouldShowTitlebarTabs =
            state.hasTabs &&
            state.tabPresentationMode == .horizontalTitlebar &&
            !state.hidesTitlebarTabs &&
            !state.isDemoModeEnabled &&
            !state.isOverviewPresentationActive

        titlebar.isHidden = !state.hasTabs || state.isDemoModeEnabled
        splitViewController.titlebarTabsController.setTabsStripVisible(shouldShowTitlebarTabs)
        splitViewController.setReaderChrome(
            showsTitlebar: shouldShowTitlebarTabs, paneStyle: state.paneStyle, usesGlass: state.usesGlass
        )
        titlebar.updateLayout()
        startTabTransferIfReady()
    }

    private func tabContainer(for mode: TabPresentationMode) -> NSView {
        mode == .verticalSidebar
            ? splitViewController.verticalTabsViewController.view
            : splitViewController.titlebarTabsController.view
    }

    private func tabImage(of view: NSView, in rect: NSRect) -> NSImage? {
        guard rect.width > 1, rect.height > 1,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        return image
    }

    private func presentationItems(for mode: TabPresentationMode) -> [(id: String, view: NSView)] {
        mode == .verticalSidebar
            ? splitViewController.verticalTabsViewController.presentationItems()
            : splitViewController.titlebarTabsController.presentationItems()
    }

    private func transferFrame(_ rect: NSRect, from view: NSView, in window: NSWindow, to panel: NSPanel) -> NSRect {
        panel.convertFromScreen(window.convertToScreen(view.convert(rect, to: nil)))
    }

    private func presentationSnapshots(for mode: TabPresentationMode, panel: NSPanel) -> [String: TabSnapshot] {
        var snapshots: [String: TabSnapshot] = [:]
        guard let window else { return snapshots }
        for item in presentationItems(for: mode) {
            let view = item.view
            let visible = view.visibleRect.intersection(view.bounds)
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor,
                  let image = tabImage(of: view, in: visible) else { continue }
            snapshots[item.id] = TabSnapshot(frame: transferFrame(visible, from: view, in: window, to: panel), image: image)
        }
        return snapshots
    }

    private func transferCell(_ snapshot: TabSnapshot, id: String) -> (view: NSView, image: NSImageView) {
        let view = NSView(frame: snapshot.frame)
        view.identifier = NSUserInterfaceItemIdentifier(id)
        view.wantsLayer = true
        if !snapshot.isComposited {
            window?.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.layer?.backgroundColor = NightModeStyle.readerBackdropColor.cgColor
            }
        }
        let image = NSImageView(frame: view.bounds)
        image.autoresizingMask = [.width, .height]
        image.imageScaling = .scaleAxesIndependently
        image.image = snapshot.image
        view.addSubview(image)
        return (view, image)
    }

    private func inFlightTabSnapshots() -> [String: TabSnapshot]? {
        guard let transfer = tabTransfer else { return nil }
        guard transfer.isAnimating else { return transfer.sources }
        var snapshots: [String: TabSnapshot] = [:]
        for (id, cell) in transfer.cells {
            guard let layer = cell.view.layer?.presentation() else {
                snapshots[id] = transfer.sources[id]
                continue
            }
            guard layer.opacity > 0.01, layer.bounds.width > 1, layer.bounds.height > 1 else { continue }
            let scale = window?.backingScaleFactor ?? 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(layer.bounds.width * scale),
                pixelsHigh: Int(layer.bounds.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = layer.bounds.size
            if let context = NSGraphicsContext(bitmapImageRep: rep) {
                context.cgContext.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
                layer.render(in: context.cgContext)
            }
            let image = NSImage(size: layer.bounds.size)
            image.addRepresentation(rep)
            snapshots[id] = TabSnapshot(frame: layer.frame, image: image, isComposited: true)
        }
        return snapshots
    }

    @discardableResult
    private func beginTabTransferIfNeeded() -> Bool {
        guard let window, splitViewController.canAnimateSidebarChanges,
              !isDemoModeEnabled, !isAllPagesOverviewActive,
              let previous = appliedWindowChromeState, !previous.hidesTitlebarTabs,
              previous.tabPresentationMode == .horizontalTitlebar || previous.isTabsPaneVisible,
              previous.tabPresentationMode != documentStore.tabPresentationMode(in: windowID) else { return false }
        // A reversal starts from the displayed layer positions, not the final
        // layout already prepared beneath the previous animation.
        let interrupted = inFlightTabSnapshots()
        cancelTabTransfer()

        let panel = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("tabPresentationTransfer")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.appearance = window.effectiveAppearance
        let canvas = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        canvas.wantsLayer = true
        panel.contentView = canvas
        let sources = interrupted ?? presentationSnapshots(for: previous.tabPresentationMode, panel: panel)
        guard !sources.isEmpty else { return false }

        // Keep native window controls above every moving navigation item.
        let maskPath = CGMutablePath()
        maskPath.addRect(canvas.bounds)
        for button in [window.standardWindowButton(.closeButton), window.standardWindowButton(.miniaturizeButton),
                       window.standardWindowButton(.zoomButton)].compactMap({ $0 }) + titlebar.sidebarButtons
            where button.window === window && !button.isHidden {
            maskPath.addRect(transferFrame(button.bounds, from: button, in: window, to: panel).insetBy(dx: -2, dy: -2))
        }
        let mask = CAShapeLayer()
        mask.frame = canvas.bounds
        mask.path = maskPath
        mask.fillRule = .evenOdd
        canvas.layer?.mask = mask

        let container = tabContainer(for: previous.tabPresentationMode)
        let visibleItems = presentationItems(for: previous.tabPresentationMode).filter { sources[$0.id] != nil }
        visibleItems.forEach { $0.view.alphaValue = 0 }
        var bounds = container.bounds
        if previous.tabPresentationMode == .verticalSidebar {
            let insets = container.safeAreaInsets
            bounds.origin.y += container.isFlipped ? insets.top : insets.bottom
            bounds.size.height -= insets.top + insets.bottom
        }
        let backdrop = NSImageView(frame: transferFrame(bounds, from: container, in: window, to: panel))
        backdrop.image = tabImage(of: container, in: bounds)
        backdrop.imageScaling = .scaleAxesIndependently
        canvas.addSubview(backdrop)
        visibleItems.forEach { $0.view.alphaValue = 1 }
        var cells: [String: (view: NSView, image: NSImageView)] = [:]
        for (id, snapshot) in sources {
            let cell = transferCell(snapshot, id: id)
            canvas.addSubview(cell.view)
            cells[id] = cell
        }
        let targetMode = documentStore.tabPresentationMode(in: windowID)
        tabTransfer = TabTransfer(targetMode: targetMode,
                                  panel: panel, sources: sources, cells: cells, backdrop: backdrop)
        container.alphaValue = 0
        tabContainer(for: targetMode).alphaValue = 0
        window.addChildWindow(panel, ordered: .above)
        return true
    }

    private func startTabTransferIfReady() {
        guard var transfer = tabTransfer, !transfer.isAnimating, let window,
              !splitViewController.isApplyingSidebarLayout,
              appliedWindowChromeState?.tabPresentationMode == transfer.targetMode else { return }
        transfer.isAnimating = true
        tabTransfer = transfer

        // Finish the real destination layout and scrolling before measuring any
        // endpoints. Nothing is moved or remeasured after this single animation.
        window.layoutIfNeeded()
        if transfer.targetMode == .verticalSidebar {
            splitViewController.verticalTabsViewController.revealActiveTabForTransition()
        } else {
            splitViewController.titlebarTabsController.revealActiveTabForTransition()
        }
        window.layoutIfNeeded()
        let targets = presentationSnapshots(for: transfer.targetMode, panel: transfer.panel)
        tabTransfer?.targets = targets
        var cells = transfer.cells
        for (id, snapshot) in targets where cells[id] == nil {
            let cell = transferCell(snapshot, id: id)
            cell.view.alphaValue = 0
            transfer.panel.contentView?.addSubview(cell.view)
            cells[id] = cell
        }
        tabTransfer?.cells = cells
        var incomingImages: [String: NSImageView] = [:]
        for (id, cell) in cells {
            guard let snapshot = targets[id], transfer.sources[id] != nil else { continue }
            let image = NSImageView(frame: cell.view.bounds)
            image.autoresizingMask = [.width, .height]
            image.imageScaling = .scaleAxesIndependently
            image.image = snapshot.image
            image.alphaValue = 0
            cell.view.addSubview(image)
            incomingImages[id] = image
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.20
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            transfer.backdrop.animator().alphaValue = 0
            for (id, cell) in cells {
                if let target = targets[id] {
                    cell.view.animator().frame = target.frame
                    cell.view.animator().alphaValue = 1
                    if let incoming = incomingImages[id] {
                        cell.image.animator().alphaValue = 0
                        incoming.animator().alphaValue = 1
                    }
                } else {
                    cell.view.animator().alphaValue = 0
                }
            }
        } completionHandler: { [weak self, panel = transfer.panel] in
            MainActor.assumeIsolated {
                guard self?.tabTransfer?.panel === panel else { return }
                self?.cancelTabTransfer()
            }
        }
    }

    private func cancelTabTransfer() {
        guard let transfer = tabTransfer else { return }
        tabTransfer = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tabContainer(for: .verticalSidebar).animator().alphaValue = 1
            tabContainer(for: .horizontalTitlebar).animator().alphaValue = 1
        }
        transfer.panel.parent?.removeChildWindow(transfer.panel)
        transfer.panel.orderOut(nil)
    }

    private func refreshWindowTitle() {
        guard let window else { return }
        let state: WindowTitleState
        if let session = documentStore.activeSession(in: windowID), session.isBlank == false {
            state = WindowTitleState(title: session.title, representedURL: session.url)
        } else {
            state = WindowTitleState(title: "Serein", representedURL: nil)
        }
        guard appliedWindowTitleState != state else { return }
        appliedWindowTitleState = state
        window.title = state.title
        window.representedURL = state.representedURL
        // AppKit resets the buttons during title changes, before windowDidUpdate.
        titlebar.alignWindowButtons()
    }

    private var readerWorkspace: ReaderWorkspaceViewController {
        splitViewController.readerWorkspaceViewController
    }

    private var hasActivePDF: Bool { documentStore.activeSession(in: windowID)?.isPDF == true }

    func fitReaderToWidth() { readerWorkspace.fitToWidth() }
    func fitReaderToTextWidth() { readerWorkspace.fitToTextWidth() }
    func fitReaderToHeight() { readerWorkspace.fitToHeight() }
    func fitReaderToPage() { readerWorkspace.fitToPage() }
    func zoomIn() { readerWorkspace.zoomIn() }
    func zoomOut() { readerWorkspace.zoomOut() }
    func goToNextPage() { readerWorkspace.goToNextPage() }
    func goToPreviousPage() { readerWorkspace.goToPreviousPage() }
    func scrollHalfPageDown() { readerWorkspace.scrollHalfPageDown() }
    func scrollHalfPageUp() { readerWorkspace.scrollHalfPageUp() }
    func goToFirstPage() { readerWorkspace.goToFirstPage() }
    func goToLastPage() { readerWorkspace.goToLastPage() }
    func navigateBack() { readerWorkspace.navigateBack() }
    func navigateForward() { readerWorkspace.navigateForward() }

    func beginPageJump() {
        guard documentStore.activeSession(in: windowID)?.isBlank == false else { return }
        readerWorkspace.cancelSplitPicker()
        let reader = readerWorkspace.activeReaderViewController()
        reader.setAllPagesOverviewActive(false)
        reader.pdfContainerView.pageCounterView.beginEditing()
    }

    var canGoBack: Bool { splitViewController.readerViewController.canGoBack }
    var canGoForward: Bool { splitViewController.readerViewController.canGoForward }

    @discardableResult
    func goToPage(_ pageIndex: Int) -> Bool {
        readerWorkspace.goToPage(pageIndex)
    }

    var currentPageCount: Int { splitViewController.readerViewController.currentPageCount }
    var selectedReaderText: String? { splitViewController.readerViewController.selectedText }

    var isAllPagesOverviewActive: Bool {
        splitViewController.readerViewController.isAllPagesOverviewActive
    }

    func setAllPagesOverviewActive(_ active: Bool) {
        splitViewController.readerViewController.setAllPagesOverviewActive(active)
    }

    func organizePages() {
        guard hasActivePDF else { return }
        readerWorkspace.cancelSplitPicker()
        readerWorkspace.activeReaderViewController().organizePages()
    }

    var pdfEditor: PDFEditorOverlay? { readerWorkspace.activeReaderViewController().pdfEditor }

    func finishPDFText(for documentID: UUID? = nil) -> Bool {
        readerWorkspace.finishPDFText(for: documentID)
    }

    func editPDF(with tool: PDFMarkupTool? = nil) {
        guard hasActivePDF else { return }
        readerWorkspace.cancelSplitPicker()
        let reader = readerWorkspace.activeReaderViewController()
        if tool == nil, reader.pdfEditor != nil { reader.endPDFEditing() }
        else { reader.editPDF(with: tool) }
    }

    @discardableResult
    func toggleAllPagesOverview() -> Bool {
        guard hasActivePDF else { return false }
        return splitViewController.readerViewController.toggleAllPagesOverview()
    }

    func toggleRightSidebarMode() {
        guard hasActivePDF else { return }
        splitViewController.rightSidebarViewController.toggleMode()
    }

    var isReadingFocusModeEnabled: Bool {
        splitViewController.readerWorkspaceViewController.isReadingFocusModeEnabled
    }

    @discardableResult
    func toggleReadingFocusMode() -> Bool {
        guard documentStore.activeSession(in: windowID)?.isBlank == false else { return isReadingFocusModeEnabled }
        return splitViewController.readerWorkspaceViewController.toggleReadingFocusMode()
    }

    var isHorizontalPanLocked: Bool {
        splitViewController.readerWorkspaceViewController.isHorizontalPanLocked
    }

    @discardableResult
    func toggleHorizontalPanLock() -> Bool {
        guard let session = documentStore.activeSession(in: windowID),
              session.isPDF,
              session.displayMode.usesBookLayout == false else {
            return isHorizontalPanLocked
        }
        return splitViewController.readerWorkspaceViewController.toggleHorizontalPanLock()
    }

    func showReadingFocusControls() {
        guard documentStore.activeSession(in: windowID)?.isBlank == false else { return }
        splitViewController.readerWorkspaceViewController.showReadingFocusControls()
    }

    func exitReaderSplit() {
        splitViewController.readerWorkspaceViewController.exitSplit()
    }

    func activateDocumentEntry(_ sessionID: UUID) {
        flushPendingReadingPositions()
        let workspace = splitViewController.readerWorkspaceViewController
        if workspace.chooseTabForSplit(sessionID) { return }
        documentStore.activateTab(sessionID: sessionID, in: windowID)
        workspace.focusActiveReader()
    }

    func showSplitPicker(layout: ReaderSplitLayout) {
        splitViewController.readerWorkspaceViewController.showSplitPicker(layout: layout)
    }

    @discardableResult
    func splitCurrentPDF(layout: ReaderSplitLayout, sessionID: UUID? = nil) -> Bool {
        splitViewController.readerWorkspaceViewController.splitActivePane(layout: layout, sessionID: sessionID)
    }

    @discardableResult
    func splitDocument(at url: URL, layout: ReaderSplitLayout) throws -> Bool {
        try splitViewController.readerWorkspaceViewController.splitActivePane(documentAt: url, layout: layout)
    }

    func focusReaderPane(_ direction: ReaderPaneDirection) {
        _ = splitViewController.readerWorkspaceViewController.focusPane(direction: direction)
    }

    func swapReaderPane(_ direction: ReaderPaneDirection) {
        _ = splitViewController.readerWorkspaceViewController.swapFocusedPane(direction: direction)
    }

    func toggleReaderPaneZoom() {
        splitViewController.readerWorkspaceViewController.togglePaneZoom()
    }

    func showQuickOutline() {
        splitViewController.showQuickOutline()
    }

    func translateSelection() {
        splitViewController.readerWorkspaceViewController.activeReaderViewController().translateSelection()
    }

    var canCopyAsLaTeX: Bool {
        readerWorkspace.activeReaderViewController().pdfView.canCopyAsLaTeX
    }

    func copyAsLaTeX() {
        readerWorkspace.activeReaderViewController().pdfView.copyAsLaTeX()
    }

    var isReaderSplitEnabled: Bool {
        documentStore.isSplitEnabled(in: windowID)
    }

    var isDemoModeEnabled: Bool {
        demoModeSnapshot != nil
    }

    var isImmersiveModeEnabled: Bool {
        // Horizontal tabs stay available when both panes are closed normally.
        hidesTitlebarTabs &&
            documentStore.isLeftSidebarVisible(in: windowID) == false &&
            documentStore.isRightSidebarVisible(in: windowID) == false &&
            documentStore.sessionCount(in: windowID) > 0
    }

    func toggleDemoMode() {
        if let snapshot = demoModeSnapshot {
            demoModeSnapshot = nil
            restoreDemoMode(from: snapshot)
            return
        }

        guard hasActivePDF else { return }
        enterDemoMode()
    }

    func handlePresentationShortcut(_ event: NSEvent) -> Bool {
        guard isDemoModeEnabled,
              ReaderShortcutsController.shouldHandlePlainShortcut(for: window?.firstResponder) else {
            return false
        }
        return splitViewController.readerWorkspaceViewController
            .activeReaderViewController().handlePresentationShortcut(event)
    }

    func toggleImmersiveMode() {
        guard documentStore.activeSession(in: windowID) != nil else { return }

        immersiveModeSnapshot = nil
        let shouldOpenBothSidebars = isImmersiveModeEnabled
        documentStore.setLeftSidebarVisible(shouldOpenBothSidebars, in: windowID)
        documentStore.setRightSidebarVisible(shouldOpenBothSidebars, in: windowID)
        hidesTitlebarTabs = !shouldOpenBothSidebars
        applyWindowChromeState()
    }

    private func enterDemoMode() {
        hideFindBar()
        setAllPagesOverviewActive(false)
        demoModeSnapshot = DemoModeSnapshot(
            wasFullScreen: window?.styleMask.contains(.fullScreen) == true,
            wasImmersiveModeEnabled: isImmersiveModeEnabled,
            hidesTitlebarTabs: hidesTitlebarTabs,
            readerState: currentDemoReaderState()
        )
        splitViewController.readerWorkspaceViewController.setPresentationEnabled(true)
        if isImmersiveModeEnabled == false {
            enterImmersiveMode()
        }
        hidesTitlebarTabs = true
        applyWindowChromeState()
        applyDemoReaderState()
        if window?.isVisible == true,
           window?.styleMask.contains(.fullScreen) != true {
            window?.toggleFullScreen(nil)
        }
        scheduleDemoFitToPage()
    }

    private func restoreDemoMode(from snapshot: DemoModeSnapshot) {
        splitViewController.readerWorkspaceViewController.setPresentationEnabled(false)
        restoreDemoReaderState(snapshot.readerState)
        if snapshot.wasImmersiveModeEnabled == false, let immersiveModeSnapshot {
            self.immersiveModeSnapshot = nil
            restoreImmersiveMode(from: immersiveModeSnapshot)
        }
        hidesTitlebarTabs = snapshot.hidesTitlebarTabs
        applyWindowChromeState()
        if snapshot.wasFullScreen == false,
           window?.isVisible == true,
           window?.styleMask.contains(.fullScreen) == true {
            window?.toggleFullScreen(nil)
        }
    }

    private func enterImmersiveMode() {
        immersiveModeSnapshot = ImmersiveModeSnapshot(
            isLeftSidebarVisible: documentStore.isLeftSidebarVisible(in: windowID),
            isRightSidebarVisible: documentStore.isRightSidebarVisible(in: windowID)
        )
        documentStore.setLeftSidebarVisible(false, in: windowID)
        documentStore.setRightSidebarVisible(false, in: windowID)
        hidesTitlebarTabs = true
        applyWindowChromeState()
    }

    private func restoreImmersiveMode(from snapshot: ImmersiveModeSnapshot) {
        documentStore.setLeftSidebarVisible(snapshot.isLeftSidebarVisible, in: windowID)
        documentStore.setRightSidebarVisible(snapshot.isRightSidebarVisible, in: windowID)
        applyWindowChromeState()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        titlebar.updateLayout()
        guard let snapshot = demoModeSnapshot else { return }
        demoModeSnapshot = nil
        restoreDemoMode(from: snapshot)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioningFullScreen = false
        titlebar.updateLayout()
        guard demoModeSnapshot != nil else { return }
        scheduleDemoFitToPage()
    }

    func windowDidMove(_ notification: Notification) {
        recordWindowFrameIfEligible()
    }

    func windowDidResize(_ notification: Notification) {
        cancelTabTransfer()
        titlebar.updateLayout()
        if window?.inLiveResize != true {
            recordWindowFrameIfEligible()
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        recordWindowFrameIfEligible()
    }

    func windowDidUpdate(_ notification: Notification) {
        titlebar.alignWindowButtons()
    }

    func windowDidResignKey(_ notification: Notification) {
        pdfEditor?.finishText()
        readerWorkspace.activeReaderViewController().annotationInteraction.dismissColorTools()
        hideDocumentPreview()
        cancelTabTransfer()
    }

    func installPlainShortcutHandler(_ handler: @escaping (NSEvent, NSWindow) -> Bool) {
        guard let window = window as? ReaderShortcutWindow else { return }
        window.plainShortcutHandler = handler
    }

    private func activateNumberedTab(_ oneBasedIndex: Int) {
        let sessions = documentStore.sessions(in: windowID)
        let index = oneBasedIndex - 1
        guard sessions.indices.contains(index) else { return }

        let sessionID = sessions[index].id
        if splitViewController.readerWorkspaceViewController.chooseTabForSplit(sessionID) { return }
        documentStore.activateTab(sessionID: sessionID, in: windowID)
    }

    func installCodexShareHandlers(
        selectionHandler: @escaping (String, UUID) -> Void,
        pageImageHandler: @escaping (NSImage, Int, UUID) -> Void
    ) {
        installReaderInteraction { [weak self] reader in
            reader.onSendSelectionToCodexRequested = { [weak self] text in
                guard let self else { return }
                selectionHandler(text, self.windowID)
            }
            reader.onSendPageImageToCodexRequested = { [weak self] image, pageNumber in
                guard let self else { return }
                pageImageHandler(image, pageNumber, self.windowID)
            }
        }
    }

    func installReaderInteraction(_ installer: @escaping (ReaderViewController) -> Void) {
        readerInteractionInstallers.append(installer)
        splitViewController.readerWorkspaceViewController.allReaderViewControllers.forEach(installer)
    }

    func installOpenWithMenuProvider(_ provider: @escaping (UUID, UUID) -> NSMenu?) {
        splitViewController.verticalTabsViewController.onOpenWithMenuRequested = { [weak self] sessionID in
            guard let self else { return nil }
            return provider(sessionID, self.windowID)
        }
        splitViewController.titlebarTabsController.onOpenWithMenuRequested = { [weak self] sessionID in
            guard let self else { return nil }
            return provider(sessionID, self.windowID)
        }
    }

    func installRevealInFinderHandler(_ handler: @escaping (UUID, UUID) -> Void) {
        splitViewController.verticalTabsViewController.onRevealInFinderRequested = { [weak self] sessionID in
            guard let self else { return }
            handler(sessionID, self.windowID)
        }
        splitViewController.titlebarTabsController.onRevealInFinderRequested = { [weak self] sessionID in
            guard let self else { return }
            handler(sessionID, self.windowID)
        }
    }

    func requestCloseActiveSession() {
        if splitViewController.readerWorkspaceViewController.cancelSplitPicker() { return }
        if documentStore.isSplitEnabled(in: windowID) {
            _ = splitViewController.readerWorkspaceViewController.closeFocusedPane()
            return
        }

        let selectedSessionIDs = documentStore.selectedSessionIDsInWindowOrder(in: windowID)
        if selectedSessionIDs.count > 1 {
            requestCloseSessions(selectedSessionIDs)
            return
        }

        guard let sessionID = documentStore.activeSessionID(in: windowID) else { return }
        requestCloseSession(sessionID)
    }

    private func requestCloseSessions(_ sessionIDs: [UUID]) {
        for sessionID in sessionIDs {
            guard requestCloseSession(sessionID) else { return }
        }
        if documentStore.isSplitEnabled(in: windowID),
           documentStore.sessionCount(in: windowID) < 2 {
            documentStore.setSplitEnabled(false, in: windowID)
        }
    }

    @discardableResult
    func requestCloseSession(_ sessionID: UUID, collapseSplitKeeping survivorPane: ReaderPane? = nil) -> Bool {
        guard finishPDFText() else { return false }
        guard let session = documentStore.session(for: sessionID) else { return true }
        guard session.isDirty, documentStore.exclusiveDirtySessions(in: windowID).contains(where: {
            $0.id == documentStore.documentSessionID(for: sessionID)
        }) else {
            closeSession(sessionID, collapseSplitKeeping: survivorPane)
            return true
        }

        switch presentUnsavedChangesAlert(
            title: L10n.text("Save changes to “\(session.title)” before closing?", "关闭“\(session.title)”前保存更改？"),
            detail: L10n.text("Closing without saving will discard your changes.", "如果不保存，关闭后将丢失这些更改。")
        ) {
        case .save:
            do {
                try documentStore.saveAnnotations(for: sessionID)
                closeSession(sessionID, collapseSplitKeeping: survivorPane)
                return true
            } catch {
                presentSaveError(error)
                return false
            }
        case .discard:
            closeSession(sessionID, collapseSplitKeeping: survivorPane)
            return true
        case .cancel:
            return false
        }
    }

    private func closeSession(_ sessionID: UUID, collapseSplitKeeping survivorPane: ReaderPane?) {
        flushPendingReadingPositions()
        documentStore.close(sessionID: sessionID, from: windowID)

        guard let survivorPane,
              documentStore.isSplitEnabled(in: windowID) else { return }

        documentStore.setFocusedPane(survivorPane, in: windowID)
        documentStore.setSplitEnabled(false, in: windowID)
    }

    func flushPendingReadingPositions() {
        readerWorkspace.flushPendingReadingPositions()
    }

    func prepareForApplicationTermination() -> Bool {
        guard finishPDFText() else { return false }
        if allowsTerminationWithoutPrompt {
            allowsTerminationWithoutPrompt = false
            return true
        }

        let dirtySessions = documentStore.sessions.filter(\.isDirty)
        guard dirtySessions.isEmpty == false else { return true }

        let detail: String
        if dirtySessions.count == 1, let session = dirtySessions.first {
            detail = L10n.text("“\(session.title)” still has unsaved changes.", "“\(session.title)”仍有未保存的更改。")
        } else {
            let titles = dirtySessions.prefix(3).map(\.title).joined(separator: "\n")
            let suffix = dirtySessions.count > 3 ? "\n…" : ""
            detail = L10n.text("These documents still have unsaved changes:\n\(titles)\(suffix)", "以下文档仍有未保存的更改：\n\(titles)\(suffix)")
        }

        switch presentUnsavedChangesAlert(
            title: L10n.text("Save changes before quitting Serein?", "退出 Serein 前保存更改？"),
            detail: detail
        ) {
        case .save:
            do {
                try dirtySessions.forEach { try documentStore.saveAnnotations(for: $0.id) }
                allowsTerminationWithoutPrompt = true
                return true
            } catch {
                presentSaveError(error)
                return false
            }
        case .discard:
            allowsTerminationWithoutPrompt = true
            return true
        case .cancel:
            return false
        }
    }

    func prepareForWindowClosure() -> Bool {
        guard finishPDFText() else { return false }
        let dirtySessions = documentStore.exclusiveDirtySessions(in: windowID)
        guard dirtySessions.isEmpty == false else { return true }

        let detail: String
        if dirtySessions.count == 1, let session = dirtySessions.first {
            detail = L10n.text("“\(session.title)” is only open in this window. Closing it will discard unsaved changes.", "“\(session.title)” 只在当前窗口打开，关闭窗口会丢失未保存的更改。")
        } else {
            let titles = dirtySessions.prefix(3).map(\.title).joined(separator: "\n")
            let suffix = dirtySessions.count > 3 ? "\n…" : ""
            detail = L10n.text("These documents are only open in this window. Closing it will discard unsaved changes:\n\(titles)\(suffix)", "这些文档只在当前窗口打开，关闭窗口会丢失未保存的更改:\n\(titles)\(suffix)")
        }

        switch presentUnsavedChangesAlert(
            title: L10n.text("Save changes before closing this window?", "关闭此窗口前保存更改？"),
            detail: detail
        ) {
        case .save:
            do {
                try dirtySessions.forEach { try documentStore.saveAnnotations(for: $0.id) }
                return true
            } catch {
                presentSaveError(error)
                return false
            }
        case .discard:
            // Closing the window releases its exclusive sessions, even if a
            // source file has moved or disappeared.
            return true
        case .cancel:
            return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shouldCloseHandler?(self) ?? true
    }

    func windowWillClose(_ notification: Notification) {
        hideDocumentPreview()
        cancelTabTransfer()
        splitViewController.readerWorkspaceViewController.setPresentationEnabled(false)
        didCloseHandler?(self)
    }

    @discardableResult
    func triggerAnnotationShortcut(_ type: AnnotationMarkupType) -> Bool {
        readerWorkspace.triggerAnnotationShortcut(type)
    }

    @discardableResult
    func addOrEditComment() -> Bool {
        readerWorkspace.addOrEditComment()
    }

    @discardableResult
    func exitTransientReaderState() -> Bool {
        if readerWorkspace.activeReaderViewController().annotationInteraction.dismissColorTools() { return true }
        if pdfEditor != nil {
            readerWorkspace.activeReaderViewController().endPDFEditing()
            return true
        }
        if isFindBarVisible {
            hideFindBar()
            return true
        }
        if isAllPagesOverviewActive {
            setAllPagesOverviewActive(false)
            return true
        }
        if isDemoModeEnabled {
            if splitViewController.readerWorkspaceViewController.activeReaderViewController()
                .exitPresentationTool() {
                return true
            }
            toggleDemoMode()
            return true
        }
        if isAnnotationModeEnabled {
            exitHighlightMode()
            return true
        }
        return false
    }

    func exitHighlightMode() { readerWorkspace.exitHighlightMode() }
    @discardableResult
    func removeHighlightUnderCursor() -> Bool { readerWorkspace.removeHighlightUnderCursor() }

    @discardableResult
    func undoLastHighlight() -> Bool { readerWorkspace.undoLastHighlight() }

    var hasUndoableHighlight: Bool {
        splitViewController.readerViewController.hasUndoableHighlight
    }

    var hasRedoableHighlight: Bool {
        splitViewController.readerViewController.hasRedoableHighlight
    }

    func redoLastHighlight() -> Bool { readerWorkspace.redoLastHighlight() }

    func refreshLanguage() {
        if let state = appliedWindowChromeState {
            refreshSidebarToggles(state)
        }
        splitViewController.readerWorkspaceViewController.refreshLanguage()
        splitViewController.rightSidebarViewController.refreshLanguage()
        splitViewController.titlebarTabsController.refreshChromeColors()
        refreshWindowTitle()
    }

    func refreshThemeAppearance() {
        cancelTabTransfer()
        let sheet = window?.attachedSheet?.contentViewController
        (sheet as? PDFMergeController)?.refreshTheme()
        (sheet as? PDFSignatureController)?.refreshTheme(usesGlass: documentStore.appConfiguration.layout.usesGlass)
        window?.backgroundColor = SplitViewController.splitBackgroundColor
        titlebar.refreshChromeColors()
        splitViewController.refreshChromeColors()
    }

    func saveAnnotations() throws {
        guard hasActivePDF else { return }
        try readerWorkspace.saveAnnotations()
    }

    func showFindBar(scope: SearchScope? = nil) {
        splitViewController.showFindBar(scope: scope)
    }

    func hideFindBar() {
        readerWorkspace.hideFindBar()
    }

    var isFindBarVisible: Bool {
        splitViewController.readerViewController.isFindBarVisible
    }

    @discardableResult
    func findNextMatch() -> Bool {
        splitViewController.findNextMatch()
    }

    @discardableResult
    func findPreviousMatch() -> Bool {
        splitViewController.findPreviousMatch()
    }

    var isAnnotationModeEnabled: Bool {
        splitViewController.readerViewController.isAnnotationModeEnabled
    }

    var highlightColorTools: HighlightToolsView? {
        splitViewController.readerViewController.annotationInteraction.colorTools
    }

    var isNightModeEnabled: Bool {
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private enum UnsavedChangesDecision {
        case save
        case discard
        case cancel
    }

    private func presentUnsavedChangesAlert(title: String, detail: String) -> UnsavedChangesDecision {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L10n.text("Save", "保存"))
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))
        alert.addButton(withTitle: L10n.text("Discard", "不保存"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .save
        case .alertThirdButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    private func presentSaveError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = L10n.text("Failed to save annotations", "无法保存批注")
        alert.runModal()
    }

    private func currentDemoReaderState() -> DemoReaderState? {
        guard let session = documentStore.activeSession(in: windowID) else { return nil }
        return DemoReaderState(
            sessionID: session.id,
            displayMode: session.displayMode,
            scaleMode: session.scaleMode,
            zoomScale: session.zoomScale
        )
    }

    private func applyDemoReaderState() {
        guard let sessionID = demoModeSnapshot?.readerState?.sessionID,
              documentStore.session(for: sessionID) != nil else { return }
        documentStore.setDisplayMode(.singlePage, for: sessionID)
        fitReaderToPage()
    }

    private func restoreDemoReaderState(_ state: DemoReaderState?) {
        guard let state,
              documentStore.session(for: state.sessionID) != nil else { return }
        documentStore.setDisplayMode(state.displayMode, for: state.sessionID)
        documentStore.setScaleMode(state.scaleMode, scaleFactor: state.zoomScale, for: state.sessionID)
    }

    private func scheduleDemoFitToPage() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.demoModeSnapshot != nil else { return }
            self.window?.layoutIfNeeded()
            self.fitReaderToPage()
            self.window?.layoutIfNeeded()
        }
    }

    private struct DemoModeSnapshot {
        let wasFullScreen: Bool
        let wasImmersiveModeEnabled: Bool
        let hidesTitlebarTabs: Bool
        let readerState: DemoReaderState?
    }

    private struct ImmersiveModeSnapshot {
        let isLeftSidebarVisible: Bool
        let isRightSidebarVisible: Bool
    }

    private struct DemoReaderState {
        let sessionID: UUID
        let displayMode: ReaderDisplayMode
        let scaleMode: ReaderScaleMode
        let zoomScale: CGFloat
    }
}

#if DEBUG
extension MainWindowController {
    var testingTabTransferSourceFrames: [String: NSRect] {
        tabTransfer?.sources.mapValues { $0.frame } ?? [:]
    }

    var testingTabTransferTargetFrames: [String: NSRect] {
        tabTransfer?.targets.mapValues { $0.frame } ?? [:]
    }
}
#endif
