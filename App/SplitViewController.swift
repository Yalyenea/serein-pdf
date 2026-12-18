import AppKit
import QuartzCore

private final class SeamlessSplitView: NSSplitView {
    var onAppearanceChanged: (() -> Void)?
    override var dividerThickness: CGFloat { 1 }
    override func drawDivider(in rect: NSRect) {}

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// One continuous surface behind the titlebar accessory, above all three panes.
private final class WindowChromeView: NSView {
    weak var splitView: NSSplitView?
    var paneStyle: AppConfiguration.PaneStyle = .compact { didSet { needsDisplay = true } }
    var usesGlass = false { didSet { needsDisplay = true } }
    var showsTitlebar = false { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard paneStyle == .compact, let splitView, splitView.arrangedSubviews.count == 3 else { return }
        let height = showsTitlebar ? splitView.safeAreaInsets.top : 0
        let contentHeight = bounds.height - height
        if height > 0, !usesGlass {
            ThemeManager.shared.snapshot.dynamicColor(for: .titlebarSurface).setFill()
            NSRect(x: 0, y: contentHeight, width: bounds.width, height: height).fill()
        }

        let reader = convert(splitView.arrangedSubviews[1].frame, from: splitView)
        let ink = NightModeStyle.primaryTextColor
        let shadow = NSGradient(colors: [ink.withAlphaComponent(0.11), ink.withAlphaComponent(0.025),
                                         ink.withAlphaComponent(0)])!
        if reader.minX > bounds.minX {
            shadow.draw(in: NSRect(x: reader.minX - splitView.dividerThickness, y: 0,
                                   width: 4, height: contentHeight), angle: 0)
        }
        if reader.maxX < bounds.maxX {
            shadow.draw(in: NSRect(x: reader.maxX + splitView.dividerThickness - 4, y: 0,
                                   width: 4, height: contentHeight), angle: 180)
        }
    }
}

final class SplitViewController: NSSplitViewController {
    #if DEBUG
    static var sidebarAnimationDuration: TimeInterval = 0.21
    #else
    static let sidebarAnimationDuration: TimeInterval = 0.21
    #endif

    private struct ChromeLayoutState: Equatable {
        let isLeftSidebarVisible: Bool
        let isRightSidebarVisible: Bool
        let leftSidebarWidth: CGFloat
        let rightSidebarWidth: CGFloat
    }

    let documentStore: DocumentStore
    let windowID: UUID
    let verticalTabsViewController: VerticalTabsViewController
    let readerWorkspaceViewController: ReaderWorkspaceViewController
    let rightSidebarViewController: RightSidebarViewController
    let titlebarTabsController: TitlebarTabsController
    var onReaderControllersDidChange: (() -> Void)?
    var onWillAnimateSidebarChange: (() -> Bool)?
    var onDidApplyChromeLayout: (() -> Void)?
    private var tabsSidebarItem: NSSplitViewItem!
    private var outlineSidebarItem: NSSplitViewItem!
    private var centerItem: NSSplitViewItem!
    private var hasAppliedSidebarWidths = false
    private var isApplyingSidebarWidths = false
    /// True while collapse/width is driven from store — ignore reverse sync from split geometry.
    private var isApplyingChromeLayout = false
    private var pendingSidebarAnimations = 0
    var isApplyingSidebarLayout: Bool { isApplyingChromeLayout }
    private var pendingSidebarWidthApply = false
    private var appliedChromeLayoutState: ChromeLayoutState?
    private let chromeView = WindowChromeView()
    private let material = ReaderWindowMaterial(frame: .zero)
    var onSplitGeometryChanged: (() -> Void)?

    var readerViewController: ReaderViewController {
        readerWorkspaceViewController.activeReaderViewController()
    }

    var canAnimateSidebarChanges: Bool {
        // A background reader can settle its layout while Settings keeps focus.
        guard let window = view.window, window.isVisible, window.isKeyWindow else { return false }
        return Self.sidebarAnimationDuration > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        verticalTabsViewController = VerticalTabsViewController(documentStore: documentStore, windowID: windowID)
        readerWorkspaceViewController = ReaderWorkspaceViewController(
            documentStore: documentStore,
            windowID: windowID
        )
        rightSidebarViewController = RightSidebarViewController(documentStore: documentStore, windowID: windowID)
        titlebarTabsController = TitlebarTabsController(documentStore: documentStore, windowID: windowID)
        super.init(nibName: nil, bundle: nil)
        let surface = SeamlessSplitView()
        splitView = surface
        // App-level appearance observation can run before the window inherits it.
        surface.onAppearanceChanged = { [weak self] in
            guard let self, self.isViewLoaded else { return }
            self.refreshChromeColors()
        }
        wireInteractions()
        rightSidebarViewController.configure(pdfView: readerWorkspaceViewController.activeReaderViewController().pdfView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    convenience init(documentStore: DocumentStore) {
        self.init(documentStore: documentStore, windowID: documentStore.defaultWindowID)
    }

    /// Shared window/chrome plane — matches reader backdrop for seamless panes.
    static var splitBackgroundColor: NSColor { NightModeStyle.readerBackdropColor }

    static var dividerBackgroundColor: NSColor { NightModeStyle.chromeDividerColor }

    static var selectedChromeBackgroundColor: NSColor { NightModeStyle.selectedChromeBackgroundColor }

    static var chromeStrokeColor: NSColor { NightModeStyle.chromeStrokeColor }

    func setReaderChrome(showsTitlebar: Bool, paneStyle: AppConfiguration.PaneStyle, usesGlass: Bool) {
        if chromeView.usesGlass != usesGlass {
            chromeView.usesGlass = usesGlass
            material.isHidden = !usesGlass
            verticalTabsViewController.setUsesWindowMaterial(usesGlass)
            titlebarTabsController.usesGlassSelection = usesGlass
            (rightSidebarViewController.view as? SidebarMaterialView)?.usesWindowMaterial = usesGlass
            applyChromeColors()
        }
        guard chromeView.showsTitlebar != showsTitlebar || chromeView.paneStyle != paneStyle else { return }
        chromeView.showsTitlebar = showsTitlebar
        chromeView.paneStyle = paneStyle
        func updatePanel() {
            readerWorkspaceViewController.setPanelLayout(showsTitlebar: showsTitlebar, style: paneStyle)
            updatePanelClearance()
        }
        if isApplyingChromeLayout {
            readerWorkspaceViewController.prepareReadersForChromeLayoutChange()
            updatePanel()
        } else {
            readerWorkspaceViewController.reflowReadersPreservingViewport {
                updatePanel()
                view.layoutSubtreeIfNeeded()
            }
        }
    }

    private func updatePanelClearance() {
        guard !chromeView.showsTitlebar else { return }
        func revealedFraction(_ pane: NSView) -> CGFloat {
            guard !pane.isHiddenOrHasHiddenAncestor, pane.bounds.width > 0 else { return 0 }
            return pane.visibleRect.intersection(pane.bounds).width / pane.bounds.width
        }
        readerWorkspaceViewController.updatePanelClearance(
            leftVisible: revealedFraction(verticalTabsViewController.view),
            rightVisible: revealedFraction(rightSidebarViewController.view)
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.wantsLayer = true
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autosaveName = nil
        splitView.wantsLayer = true
        material.frame = view.bounds
        material.autoresizingMask = [.width, .height]
        view.addSubview(material, positioned: .below, relativeTo: nil)
        chromeView.splitView = splitView
        chromeView.frame = view.bounds
        chromeView.autoresizingMask = [.width, .height]
        view.addSubview(chromeView)
        applyChromeColors()

        // Sidebars must out-hold the center so preferred widths survive AppKit
        // redistribution after collapse/expand (headless CI is especially aggressive).
        let sidebarHoldingPriority = NSLayoutConstraint.Priority(
            rawValue: NSLayoutConstraint.Priority.defaultLow.rawValue + 40
        )

        tabsSidebarItem = NSSplitViewItem(viewController: verticalTabsViewController)
        tabsSidebarItem.canCollapse = true
        tabsSidebarItem.holdingPriority = sidebarHoldingPriority

        centerItem = NSSplitViewItem(viewController: readerWorkspaceViewController)
        centerItem.minimumThickness = 320
        centerItem.holdingPriority = .defaultLow

        outlineSidebarItem = NSSplitViewItem(viewController: rightSidebarViewController)
        outlineSidebarItem.canCollapse = true
        outlineSidebarItem.holdingPriority = sidebarHoldingPriority

        let layout = documentStore.appConfiguration.layout
        tabsSidebarItem.minimumThickness = layout.leftSidebarMinWidth
        tabsSidebarItem.maximumThickness = layout.leftSidebarMaxWidth
        outlineSidebarItem.minimumThickness = layout.rightSidebarMinWidth
        outlineSidebarItem.maximumThickness = layout.rightSidebarMaxWidth

        addSplitViewItem(tabsSidebarItem)
        addSplitViewItem(centerItem)
        addSplitViewItem(outlineSidebarItem)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        applyStoreState()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        applyChromeLayout()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updatePanelClearance()
        scheduleSidebarWidthApply()
    }

    override func splitViewWillResizeSubviews(_ notification: Notification) {
        guard !isApplyingChromeLayout, !isApplyingSidebarWidths,
              view.window != nil else { return }
        readerWorkspaceViewController.prepareReadersForChromeLayoutChange()
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        chromeView.needsDisplay = true
        updatePanelClearance()
        onSplitGeometryChanged?()
        defer {
            if !isApplyingChromeLayout, !isApplyingSidebarWidths {
                scheduleReaderReflow()
            }
        }
        syncSidebarVisibilityFromSplitView()
        // Ignore programmatic chrome pin/collapse. Also ignore simultaneous multi-pane
        // redistribution (common on headless CI) which would clobber preferred widths.
        // A real divider drag (or test setPosition on one divider) changes only one side.
        guard isApplyingChromeLayout == false,
              isApplyingSidebarWidths == false,
              hasAppliedSidebarWidths else { return }

        let storedWidths = documentStore.sidebarWidths(in: windowID)
        let leftWidth = tabsSidebarItem?.isCollapsed == true
            ? storedWidths.left
            : splitView.arrangedSubviews[safe: 0]?.frame.width ?? storedWidths.left
        let rightWidth = outlineSidebarItem?.isCollapsed == true
            ? storedWidths.right
            : splitView.arrangedSubviews[safe: 2]?.frame.width ?? storedWidths.right
        let leftChanged = sidebarWidthChangedMeaningfully(current: leftWidth, stored: storedWidths.left)
        let rightChanged = sidebarWidthChangedMeaningfully(current: rightWidth, stored: storedWidths.right)
        guard leftChanged != rightChanged else { return }

        documentStore.updateSidebarWidths(
            left: leftChanged ? leftWidth : storedWidths.left,
            right: rightChanged ? rightWidth : storedWidths.right,
            in: windowID
        )
    }

    override func splitView(
        _ splitView: NSSplitView,
        effectiveRect proposedEffectiveRect: NSRect,
        forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        if dividerIndex == 0, documentStore.tabPresentationMode(in: windowID) == .horizontalTitlebar {
            return .zero
        }
        // Dividers are visually hidden; keep a generous drag hit-target.
        let hit: CGFloat = 8
        if splitView.isVertical {
            let midX = drawnRect.isEmpty ? proposedEffectiveRect.midX : drawnRect.midX
            return NSRect(
                x: midX - hit,
                y: 0,
                width: hit * 2,
                height: splitView.bounds.height
            )
        }
        let midY = drawnRect.isEmpty ? proposedEffectiveRect.midY : drawnRect.midY
        return NSRect(
            x: 0,
            y: midY - hit,
            width: splitView.bounds.width,
            height: hit * 2
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        if isApplyingChromeLayout {
            // AppKit can reverse a slide in place. Keep the original PDF anchor.
            if pendingSidebarAnimations > 0, notification.isOnlySidebarVisibilityChange,
               collapseStateDiffersFromStore {
                animateSidebarChange()
            }
            return
        }
        if notification.isOnlySidebarVisibilityChange {
            // Visibility is store-owned. Collapse + preferred widths + reader reflow
            // must run as one chrome pass so sidebars never "overlay" the PDF.
            applyChromeLayout(syncRightSidebarMode: false, forceWidthReapply: true)
            return
        }
        if notification.isOnlyRightSidebarModeChange {
            return
        }
        if notification.isOnlyReadingPositionChange {
            return
        }
        let change = notification.documentStoreChange
        guard change.intersection([.content, .tabs, .appearance]).isEmpty == false else { return }

        guard appliedChromeLayoutState != chromeLayoutState() else { return }
        applyChromeLayout(syncRightSidebarMode: false)
    }

    /// Chrome pass from store:
    /// - always: collapse/expand from visibility flags
    /// - always: pin visible sidebars to preferred widths when needed
    /// - on visibility toggle (`forceWidthReapply`): settle layout, re-pin widths,
    ///   reflow fit-width/fit-height so the PDF tracks the center remainder
    private func applyChromeLayout(syncRightSidebarMode: Bool = true, forceWidthReapply: Bool = false) {
        guard isApplyingChromeLayout == false else { return }
        let animate = forceWidthReapply
            && canAnimateSidebarChanges
            && appliedChromeLayoutState != nil
            && collapseStateDiffersFromStore
        // A tab-layout transfer measures the real final layout synchronously,
        // then animates all navigation items together above it.
        let transfersTabs = animate && (onWillAnimateSidebarChange?() ?? false)
        if forceWidthReapply {
            readerWorkspaceViewController.prepareReadersForChromeLayoutChange(animated: animate)
        }
        isApplyingChromeLayout = true

        if animate && !transfersTabs {
            animateSidebarChange()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            applyCollapseStateFromStore(animated: false)
        }
        finishChromeLayout(syncRightSidebarMode: syncRightSidebarMode, forceWidthReapply: forceWidthReapply)
        isApplyingChromeLayout = false
        onDidApplyChromeLayout?()
    }

    private func animateSidebarChange() {
        // A reversed expansion can leave AppKit with the partially open width.
        // Resolve the hidden item's width before AppKit measures the next slide.
        if let widths = targetSidebarWidths() {
            if tabsSidebarItem.isCollapsed, let left = widths.left {
                tabsSidebarItem.minimumThickness = left
            }
            if outlineSidebarItem.isCollapsed, let right = widths.right {
                let minimum = documentStore.appConfiguration.layout.rightSidebarMinWidth
                outlineSidebarItem.minimumThickness = max(minimum, right - splitView.dividerThickness)
            }
            splitView.layoutSubtreeIfNeeded()
        }
        pendingSidebarAnimations += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.sidebarAnimationDuration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.22, 1)
            applyCollapseStateFromStore(animated: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingSidebarAnimations -= 1
                guard self.pendingSidebarAnimations == 0 else { return }
                self.tabsSidebarItem.minimumThickness = self.documentStore.appConfiguration.layout.leftSidebarMinWidth
                self.outlineSidebarItem.minimumThickness = self.documentStore.appConfiguration.layout.rightSidebarMinWidth
                // Workspace changes can also affect the desired outline visibility.
                if self.collapseStateDiffersFromStore {
                    self.isApplyingChromeLayout = false
                    self.applyChromeLayout(syncRightSidebarMode: false, forceWidthReapply: true)
                    return
                }
                self.finishChromeLayout(syncRightSidebarMode: false, forceWidthReapply: true)
                self.isApplyingChromeLayout = false
                self.onDidApplyChromeLayout?()
            }
        }
    }

    private func finishChromeLayout(syncRightSidebarMode: Bool, forceWidthReapply: Bool) {
        if forceWidthReapply {
            splitView.layoutSubtreeIfNeeded()
            hasAppliedSidebarWidths = false
        }
        applySidebarWidthsForWindow()

        if forceWidthReapply {
            // Collapse/expand + first pin can still redistribute under AppKit layout.
            // Re-pin after settling so preferred widths stick (especially headless CI).
            splitView.layoutSubtreeIfNeeded()
            view.layoutSubtreeIfNeeded()
            hasAppliedSidebarWidths = false
            applySidebarWidthsForWindow()
            readerWorkspaceViewController.reflowReadersForChromeLayoutChange()
        }

        if syncRightSidebarMode {
            rightSidebarViewController.applyStateFromStore()
        }
        appliedChromeLayoutState = chromeLayoutState()
    }

    private func chromeLayoutState() -> ChromeLayoutState {
        let widths = documentStore.sidebarWidths(in: windowID)
        return ChromeLayoutState(
            isLeftSidebarVisible: documentStore.isLeftSidebarVisible(in: windowID),
            isRightSidebarVisible: documentStore.isRightSidebarVisible(in: windowID),
            leftSidebarWidth: widths.left,
            rightSidebarWidth: widths.right
        )
    }

    private func applyStoreState(syncRightSidebarMode: Bool = true) {
        applyChromeLayout(syncRightSidebarMode: syncRightSidebarMode)
    }

    private var collapseStateDiffersFromStore: Bool {
        return tabsSidebarItem.isCollapsed == documentStore.isLeftSidebarVisible(in: windowID)
            || outlineSidebarItem.isCollapsed == documentStore.isRightSidebarVisible(in: windowID)
    }

    private func applyCollapseStateFromStore(animated: Bool) {
        let leftShouldCollapse = !documentStore.isLeftSidebarVisible(in: windowID)
        let rightShouldCollapse = !documentStore.isRightSidebarVisible(in: windowID)
        if tabsSidebarItem.isCollapsed != leftShouldCollapse {
            if animated { tabsSidebarItem.animator().isCollapsed = leftShouldCollapse }
            else { tabsSidebarItem.isCollapsed = leftShouldCollapse }
        }
        if outlineSidebarItem.isCollapsed != rightShouldCollapse {
            if animated { outlineSidebarItem.animator().isCollapsed = rightShouldCollapse }
            else { outlineSidebarItem.isCollapsed = rightShouldCollapse }
        }
    }

    private var pendingReaderReflow = false

    private func scheduleReaderReflow() {
        guard !pendingReaderReflow else { return }
        pendingReaderReflow = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingReaderReflow = false
            guard !self.isApplyingChromeLayout else { return }
            self.readerWorkspaceViewController.reflowReadersForChromeLayoutChange()
        }
    }

    private func scheduleSidebarWidthApply() {
        guard pendingSidebarWidthApply == false else { return }
        pendingSidebarWidthApply = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingSidebarWidthApply = false
            guard self.isApplyingChromeLayout == false else { return }
            self.applySidebarWidthsForWindow()
        }
    }

    private func targetSidebarWidths() -> (left: CGFloat?, right: CGFloat?)? {
        let layout = documentStore.appConfiguration.layout
        let leftIsVisible = documentStore.isLeftSidebarVisible(in: windowID)
        let rightIsVisible = documentStore.isRightSidebarVisible(in: windowID)
        let preferredWidths = documentStore.sidebarWidths(in: windowID)

        let targetLeft = leftIsVisible
            ? min(max(preferredWidths.left, layout.leftSidebarMinWidth), layout.leftSidebarMaxWidth)
            : nil
        let targetRight = rightIsVisible
            ? min(max(preferredWidths.right, layout.rightSidebarMinWidth), layout.rightSidebarMaxWidth)
            : nil
        let total = splitView.bounds.width
        let dividerCount = CGFloat((leftIsVisible ? 1 : 0) + (rightIsVisible ? 1 : 0))
        let requiredWidth = (targetLeft ?? 0) + (targetRight ?? 0) + centerItem.minimumThickness
            + splitView.dividerThickness * dividerCount
        guard total >= requiredWidth else { return nil }
        return (targetLeft, targetRight)
    }

    private func applySidebarWidthsForWindow() {
        guard splitView.bounds.width > 0, splitView.arrangedSubviews.count >= 3 else { return }
        guard let (targetLeft, targetRight) = targetSidebarWidths() else {
            hasAppliedSidebarWidths = false
            return
        }
        let total = splitView.bounds.width
        let currentWidths = currentSidebarWidths()
        let alreadyApplied =
            hasAppliedSidebarWidths &&
            widthsMatch(currentWidths.left, targetWidth: targetLeft) &&
            widthsMatch(currentWidths.right, targetWidth: targetRight)
        if alreadyApplied {
            return
        }

        isApplyingSidebarWidths = true
        defer { isApplyingSidebarWidths = false }

        // Pin visible sidebars; collapsed panes stay collapsed so the center
        // receives the leftover width (no overlay).
        if let targetLeft {
            splitView.setPosition(targetLeft, ofDividerAt: 0)
        }
        if let targetRight {
            splitView.setPosition(total - targetRight, ofDividerAt: 1)
        }
        splitView.layoutSubtreeIfNeeded()

        // Second pass if AppKit nudged a divider during the first pair of sets.
        let settled = currentSidebarWidths()
        if let targetLeft, widthsMatch(settled.left, targetWidth: targetLeft) == false {
            splitView.setPosition(targetLeft, ofDividerAt: 0)
        }
        if let targetRight, widthsMatch(settled.right, targetWidth: targetRight) == false {
            splitView.setPosition(total - targetRight, ofDividerAt: 1)
        }

        hasAppliedSidebarWidths = true
    }

    private func currentSidebarWidths() -> (left: CGFloat?, right: CGFloat?) {
        let leftWidth = tabsSidebarItem?.isCollapsed == true ? nil : splitView.arrangedSubviews[safe: 0]?.frame.width
        let rightWidth = outlineSidebarItem?.isCollapsed == true ? nil : splitView.arrangedSubviews[safe: 2]?.frame.width
        return (leftWidth, rightWidth)
    }

    private func widthsMatch(_ currentWidth: CGFloat?, targetWidth: CGFloat?) -> Bool {
        switch (currentWidth, targetWidth) {
        case (nil, nil):
            true
        case let (currentWidth?, targetWidth?):
            abs(currentWidth - targetWidth) <= 1
        default:
            false
        }
    }

    private func sidebarWidthChangedMeaningfully(current: CGFloat?, stored: CGFloat?) -> Bool {
        switch (current, stored) {
        case (nil, nil):
            false
        case let (current?, stored?):
            abs(current - stored) > 4
        default:
            true
        }
    }

    private func syncSidebarVisibilityFromSplitView() {
        // Only accept user-driven collapse (divider drag / double-click). Store-
        // driven chrome passes must not echo back through this path.
        guard isApplyingChromeLayout == false,
              isApplyingSidebarWidths == false else { return }

        let leftIsVisible = tabsSidebarItem?.isCollapsed != true
        let rightIsVisible = outlineSidebarItem?.isCollapsed != true

        if documentStore.isLeftSidebarVisible(in: windowID) != leftIsVisible {
            documentStore.setLeftSidebarVisible(leftIsVisible, in: windowID)
        }
        if documentStore.isRightSidebarVisible(in: windowID) != rightIsVisible {
            documentStore.setRightSidebarVisible(rightIsVisible, in: windowID)
        }
    }

    func refreshChromeColors() {
        applyChromeColors()
        verticalTabsViewController.refreshChromeColors()
        readerWorkspaceViewController.refreshThemeAppearance()
        rightSidebarViewController.refreshChromeColors()
        titlebarTabsController.refreshChromeColors()
    }

    func fitToWidth() {
        readerWorkspaceViewController.fitToWidth()
    }

    func fitToTextWidth() {
        readerWorkspaceViewController.fitToTextWidth()
    }

    func fitToHeight() {
        readerWorkspaceViewController.fitToHeight()
    }

    func fitToPage() {
        readerWorkspaceViewController.fitToPage()
    }

    func zoomIn() {
        readerWorkspaceViewController.zoomIn()
    }

    func zoomOut() {
        readerWorkspaceViewController.zoomOut()
    }

    func goToNextPage() {
        readerWorkspaceViewController.goToNextPage()
    }

    func goToPreviousPage() {
        readerWorkspaceViewController.goToPreviousPage()
    }

    func scrollHalfPageDown() {
        readerWorkspaceViewController.scrollHalfPageDown()
    }

    func scrollHalfPageUp() {
        readerWorkspaceViewController.scrollHalfPageUp()
    }

    func goToFirstPage() {
        readerWorkspaceViewController.goToFirstPage()
    }

    func goToLastPage() {
        readerWorkspaceViewController.goToLastPage()
    }

    func navigateBack() {
        readerWorkspaceViewController.navigateBack()
    }

    func navigateForward() {
        readerWorkspaceViewController.navigateForward()
    }

    @discardableResult
    func goToPage(_ pageIndex: Int) -> Bool {
        readerWorkspaceViewController.goToPage(pageIndex)
    }

    @discardableResult
    func triggerAnnotationShortcut(_ type: AnnotationMarkupType) -> Bool {
        readerWorkspaceViewController.triggerAnnotationShortcut(type)
    }

    @discardableResult
    func addOrEditComment() -> Bool {
        readerWorkspaceViewController.addOrEditComment()
    }

    func exitHighlightMode() {
        readerWorkspaceViewController.exitHighlightMode()
    }

    func setHighlightColor(_ color: HighlightColor) {
        readerWorkspaceViewController.setHighlightColor(color)
    }

    @discardableResult
    func removeHighlightUnderCursor() -> Bool {
        readerWorkspaceViewController.removeHighlightUnderCursor()
    }

    @discardableResult
    func undoLastHighlight() -> Bool {
        readerWorkspaceViewController.undoLastHighlight()
    }

    @discardableResult
    func redoLastHighlight() -> Bool {
        readerWorkspaceViewController.redoLastHighlight()
    }

    func saveAnnotations() throws {
        try readerWorkspaceViewController.saveAnnotations()
    }

    func flushPendingReadingPositions() {
        readerWorkspaceViewController.flushPendingReadingPositions()
    }

    func showFindBar(scope: SearchScope? = nil) {
        readerWorkspaceViewController.showFindBar(scope: scope)
        syncFindStatus()
    }

    func hideFindBar() {
        readerWorkspaceViewController.hideFindBar()
    }

    @discardableResult
    func findNextMatch() -> Bool {
        guard documentStore.searchSnapshot(in: windowID).totalMatches > 0 else { return false }
        _ = rightSidebarViewController.selectNextSearchMatch(activate: true)
        syncFindStatus()
        return true
    }

    @discardableResult
    func findPreviousMatch() -> Bool {
        guard documentStore.searchSnapshot(in: windowID).totalMatches > 0 else { return false }
        _ = rightSidebarViewController.selectPreviousSearchMatch(activate: true)
        syncFindStatus()
        return true
    }

    private func applyChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let background = material.isHidden ? Self.splitBackgroundColor : NSColor.clear
            view.layer?.backgroundColor = background.cgColor
            splitView.layer?.backgroundColor = background.cgColor
            material.refreshTint()
            chromeView.needsDisplay = true
        }
    }

    private func wireInteractions() {
        let alternateActivation: (UUID) -> Void = { [weak self] sessionID in
            guard let self else { return }
            _ = self.readerWorkspaceViewController.splitActivePane(layout: .sideBySide, sessionID: sessionID)
        }
        verticalTabsViewController.onAlternateSessionActivationRequested = alternateActivation
        titlebarTabsController.onAlternateSessionActivationRequested = alternateActivation

        readerWorkspaceViewController.onFocusedReaderDidChange = { [weak self] pdfView in
            self?.rightSidebarViewController.configure(pdfView: pdfView)
            self?.syncFindStatus()
        }

        readerWorkspaceViewController.readersDidChange = { [weak self] in
            self?.wireReaderInteractions()
            self?.onReaderControllersDidChange?()
        }
        wireReaderInteractions()

        rightSidebarViewController.onActivateSearchMatch = { [weak self] match in
            self?.activateSearchMatch(match)
        }
        rightSidebarViewController.outlineViewController.onNavigationRequested = { [weak self] request in
            _ = self?.readerWorkspaceViewController.navigate(to: request)
        }
        rightSidebarViewController.outlineViewController.onQuickNavigationEnded = { [weak self] in
            self?.readerWorkspaceViewController.focusActiveReader()
        }
        rightSidebarViewController.onWillNavigateFromPages = { [weak self] in
            self?.readerWorkspaceViewController.activeReaderViewController().beginExternalNavigation()
        }
        rightSidebarViewController.onDidNavigateFromPages = { [weak self] in
            self?.readerWorkspaceViewController.activeReaderViewController().commitExternalNavigation()
        }
        rightSidebarViewController.onActivateAnnotation = { [weak self] group in
            self?.activateAnnotation(group)
        }
        rightSidebarViewController.onDeleteAnnotation = { [weak self] group in
            self?.deleteAnnotation(group)
        }
        rightSidebarViewController.onChangeAnnotationColor = { [weak self] group, color in
            self?.changeAnnotationColor(group, to: color)
        }
        rightSidebarViewController.onSearchSelectionDidChange = { [weak self] _, _ in
            self?.syncFindStatus()
        }
    }

    private func wireReaderInteractions() {
        for reader in readerWorkspaceViewController.allReaderViewControllers {
            reader.onFindActionRequested = { [weak self] action in
                self?.handleFindAction(action)
            }
            reader.shouldSuppressAnnotationPreview = { [weak self] groupID in
                self?.shouldSuppressAnnotationPreview(for: groupID) ?? false
            }
        }
    }

    func showQuickOutline() {
        if documentStore.isOutlineSidebarVisible(in: windowID),
           documentStore.rightSidebarMode(in: windowID) == .outline {
            rightSidebarViewController.outlineViewController.finishQuickNavigation()
            documentStore.setRightSidebarVisible(false, in: windowID)
        } else {
            readerWorkspaceViewController.showQuickOutline()
        }
    }

    private func handleFindAction(_ action: FindNavigationAction) {
        switch action {
        case .selectNext:
            _ = rightSidebarViewController.selectNextSearchMatch(activate: false)
        case .selectPrevious:
            _ = rightSidebarViewController.selectPreviousSearchMatch(activate: false)
        case .activateSelected:
            _ = rightSidebarViewController.activateSelectedSearchMatch()
        case .activateNext:
            _ = rightSidebarViewController.selectNextSearchMatch(activate: true)
        case .activatePrevious:
            _ = rightSidebarViewController.selectPreviousSearchMatch(activate: true)
        }
        syncFindStatus()
    }

    private func activateSearchMatch(_ match: SearchSidebarMatch) {
        let isSplit = documentStore.isSplitEnabled(in: windowID)
        let focusedSessionID = documentStore.displayedSessionID(
            for: documentStore.focusedPane(in: windowID),
            in: windowID
        )
        let activeSessionID = documentStore.activeSessionID(in: windowID)
        let alreadyShowingMatch = isSplit
            ? focusedSessionID == match.sessionID
            : activeSessionID == match.sessionID

        // Skip redundant activate for same-session find-next; store notify was wiping
        // search table selection under the full chrome observer graph.
        if alreadyShowingMatch == false {
            readerWorkspaceViewController.activeReaderViewController()
                .recordCurrentPositionForNavigation()
            let targetPane = isSplit ? documentStore.focusedPane(in: windowID) : nil
            documentStore.activate(sessionID: match.sessionID, in: windowID, targetPane: targetPane)
        }
        guard let selection = documentStore.searchSelection(for: match) else { return }
        readerWorkspaceViewController.activeReaderViewController().go(
            to: selection,
            recordHistory: alreadyShowingMatch
        )
        syncFindStatus()
    }

    private func activateAnnotation(_ group: DocumentHighlightGroup) {
        readerWorkspaceViewController.focus(on: group)
    }

    private func deleteAnnotation(_ group: DocumentHighlightGroup) {
        guard let sessionID = documentStore.activeSessionID(in: windowID) else { return }
        guard documentStore.removeHighlightGroup(group, in: sessionID) else { return }
        readerWorkspaceViewController.activeReaderViewController().pdfView.needsDisplay = true
    }

    private func changeAnnotationColor(_ group: DocumentHighlightGroup, to color: HighlightColor) {
        guard let sessionID = documentStore.activeSessionID(in: windowID) else { return }
        guard documentStore.updateHighlightColor(color, forHighlightGroup: group.groupID, in: sessionID) else {
            return
        }
        readerWorkspaceViewController.activeReaderViewController().pdfView.needsDisplay = true
    }

    private func shouldSuppressAnnotationPreview(for groupID: String) -> Bool {
        guard documentStore.isRightSidebarVisible(in: windowID),
              documentStore.rightSidebarMode(in: windowID) == .annotations else { return false }
        return rightSidebarViewController.selectedAnnotationGroupID == groupID
    }

    private func syncFindStatus() {
        let summary = rightSidebarViewController.searchResultsViewController.selectionSummary()
        readerWorkspaceViewController.activeReaderViewController().updateFindStatus(
            matchIndex: summary.selectedIndex,
            totalMatches: summary.totalMatches
        )
    }
}

#if DEBUG
extension SplitViewController {
    var testingIsApplyingChromeLayout: Bool { isApplyingChromeLayout }
}
#endif

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
