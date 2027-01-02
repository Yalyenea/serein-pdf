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
        let arrangement: SidebarArrangement
        let documentsVisible: Bool
        let navigatorVisible: Bool
        let documentsWidth: CGFloat
        let navigatorWidth: CGFloat

        func visible(on side: NavigatorPosition) -> Bool {
            (side == arrangement.documents && documentsVisible) ||
            (side == arrangement.navigator && navigatorVisible)
        }

        func width(on side: NavigatorPosition) -> CGFloat? {
            guard visible(on: side) else { return nil }
            return side == arrangement.navigator ? navigatorWidth : documentsWidth
        }

        func needsNewHosts(comparedTo old: Self?) -> Bool {
            guard let old, old.arrangement == arrangement else { return true }
            return arrangement.stacked &&
                (documentsVisible != old.documentsVisible || navigatorVisible != old.navigatorVisible)
        }
    }

    let documentStore: DocumentStore
    let windowID: UUID
    let documentPreview = FloatingTabsView(frame: .zero)
    let verticalTabsViewController: VerticalTabsViewController
    let readerWorkspaceViewController: ReaderWorkspaceViewController
    let rightSidebarViewController: RightSidebarViewController
    let titlebarTabsController: TitlebarTabsController
    var onReaderControllersDidChange: (() -> Void)?
    var onWillAnimateSidebarChange: (() -> Bool)?
    var onDidApplyChromeLayout: (() -> Void)?
    private let leftHost = SidebarHostController()
    private let rightHost = SidebarHostController()
    private var leftItem: NSSplitViewItem!
    private var rightItem: NSSplitViewItem!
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

        leftItem = NSSplitViewItem(viewController: leftHost)
        leftItem.canCollapse = true
        leftItem.holdingPriority = sidebarHoldingPriority

        centerItem = NSSplitViewItem(viewController: readerWorkspaceViewController)
        centerItem.minimumThickness = 320
        centerItem.holdingPriority = .defaultLow

        rightItem = NSSplitViewItem(viewController: rightHost)
        rightItem.canCollapse = true
        rightItem.holdingPriority = sidebarHoldingPriority

        for host in [leftHost, rightHost] {
            host.onFractionChanged = { [weak self] fraction in
                guard let self else { return }
                self.documentStore.setStackedTabsFraction(fraction, in: self.windowID)
            }
        }
        applyWidthLimits()

        addSplitViewItem(leftItem)
        addSplitViewItem(centerItem)
        addSplitViewItem(rightItem)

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
        scheduleSidebarWidthApply()
    }

    override func splitViewWillResizeSubviews(_ notification: Notification) {
        // The initial layout grows from the center pane's minimum width.
        // Only a visible viewport has a previous scale worth preserving.
        guard !isApplyingChromeLayout, !isApplyingSidebarWidths,
              view.window?.isVisible == true else { return }
        readerWorkspaceViewController.prepareReadersForChromeLayoutChange()
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        chromeView.needsDisplay = true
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
        let arrangement = SidebarArrangement(store: documentStore, windowID: windowID)
        let current = currentSidebarWidths()
        func measured(_ side: NavigatorPosition) -> CGFloat? { side == .left ? current.left : current.right }
        let tabs = arrangement.stacked ? storedWidths.left : measured(arrangement.documents) ?? storedWidths.left
        let navigator = measured(arrangement.navigator) ?? storedWidths.right
        let tabsChanged = abs(tabs - storedWidths.left) > 4
        let navigatorChanged = abs(navigator - storedWidths.right) > 4
        guard tabsChanged != navigatorChanged else { return }
        documentStore.updateSidebarWidths(
            left: tabsChanged ? tabs : storedWidths.left,
            right: navigatorChanged ? navigator : storedWidths.right,
            in: windowID
        )
    }

    override func splitView(
        _ splitView: NSSplitView,
        effectiveRect proposedEffectiveRect: NSRect,
        forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        let arrangement = SidebarArrangement(store: documentStore, windowID: windowID)
        let side: NavigatorPosition = dividerIndex == 0 ? .left : .right
        if side != arrangement.navigator,
           arrangement.stacked || documentStore.tabPresentationMode(in: windowID) == .horizontalTitlebar {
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
        if !notification.documentStoreChange.intersection([.tabs, .content, .sidebarVisibility]).isEmpty {
            documentPreview.dismiss()
        }
        if isApplyingChromeLayout {
            // AppKit can reverse a slide in place. Keep the original PDF anchor.
            if pendingSidebarAnimations > 0, notification.isOnlySidebarVisibilityChange,
               !chromeLayoutState().needsNewHosts(comparedTo: appliedChromeLayoutState), collapseStateDiffersFromStore {
                animateSidebarChange()
            }
            return
        }
        if notification.isOnlySidebarVisibilityChange || notification.documentStoreChange.contains(.sidebarVisibility)
            && notification.isLightweightStoreChange {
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
        let state = chromeLayoutState()
        let remount = state.needsNewHosts(comparedTo: appliedChromeLayoutState)
        // On first open, fit against the final sidebar widths without scaling
        // the new PDF's manual zoom relative to the empty window.
        let visibilityChanged = appliedChromeLayoutState != nil && collapseStateDiffersFromStore
        let animate = forceWidthReapply && !remount && canAnimateSidebarChanges && visibilityChanged
        // A tab-layout transfer measures the real final layout synchronously,
        // then animates all navigation items together above it.
        let transfersTabs = animate && (onWillAnimateSidebarChange?() ?? false)
        if forceWidthReapply {
            readerWorkspaceViewController.prepareReadersForChromeLayoutChange(animated: animate)
        }
        isApplyingChromeLayout = true

        if remount {
            installSidebars(state)
            hasAppliedSidebarWidths = false
        }
        if animate && !transfersTabs {
            animateSidebarChange()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            applyCollapseStateFromStore(animated: false)
        }
        finishChromeLayout(syncRightSidebarMode: syncRightSidebarMode, forceWidthReapply: forceWidthReapply || visibilityChanged)
        isApplyingChromeLayout = false
        onDidApplyChromeLayout?()
    }

    private func animateSidebarChange() {
        // A reversed expansion can leave AppKit with the partially open width.
        // Resolve the hidden item's width before AppKit measures the next slide.
        if let widths = targetSidebarWidths() {
            if pendingSidebarAnimations == 0 {
                // Divider positions mark the trailing edge of the left pane and the
                // leading edge of the right divider, respectively.
                let left = widths.left.map { $0 + splitView.dividerThickness } ?? 0
                let width = splitView.bounds.width - left - (widths.right ?? 0)
                readerWorkspaceViewController.prepareChromePreviews(forWidth: width)
            }
            if leftItem.isCollapsed, let left = widths.left {
                leftItem.minimumThickness = left
            }
            if rightItem.isCollapsed, let right = widths.right {
                let minimum = rightItem.minimumThickness
                rightItem.minimumThickness = max(minimum, right - splitView.dividerThickness)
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
                self.applyWidthLimits()
                // Tab changes can also affect the desired outline visibility.
                if self.collapseStateDiffersFromStore ||
                   self.chromeLayoutState().needsNewHosts(comparedTo: self.appliedChromeLayoutState) {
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

    func updateOverviewLayout() {
        documentPreview.dismiss()
        rightSidebarViewController.isShowingOverview = readerWorkspaceViewController.isOverviewPresentationActive
        applyChromeLayout(syncRightSidebarMode: false)
    }

    private func chromeLayoutState() -> ChromeLayoutState {
        let widths = documentStore.sidebarWidths(in: windowID)
        let showsSidebars = documentStore.sessionCount(in: windowID) > 0
            && !readerWorkspaceViewController.isOverviewPresentationActive
        let layout = documentStore.appConfiguration.layout
        return ChromeLayoutState(
            arrangement: SidebarArrangement(store: documentStore, windowID: windowID),
            documentsVisible: showsSidebars && documentStore.isLeftSidebarVisible(in: windowID),
            navigatorVisible: showsSidebars && documentStore.isRightSidebarVisible(in: windowID),
            documentsWidth: min(max(widths.left, layout.leftSidebarMinWidth), layout.leftSidebarMaxWidth),
            navigatorWidth: min(max(widths.right, layout.rightSidebarMinWidth), layout.rightSidebarMaxWidth)
        )
    }

    private func applyWidthLimits() {
        let layout = documentStore.appConfiguration.layout
        let onLeft = documentStore.navigatorPosition(in: windowID) == .left
        let navigator = onLeft ? leftItem! : rightItem!
        let documents = onLeft ? rightItem! : leftItem!
        documents.minimumThickness = layout.leftSidebarMinWidth
        documents.maximumThickness = layout.leftSidebarMaxWidth
        navigator.minimumThickness = layout.rightSidebarMinWidth
        navigator.maximumThickness = layout.rightSidebarMaxWidth
    }

    private func installSidebars(_ state: ChromeLayoutState) {
        leftHost.clear()
        rightHost.clear()
        applyWidthLimits()
        let fraction = documentStore.windowWorkspace(for: windowID)?.stackedTabsFraction
        for (side, host) in [(NavigatorPosition.left, leftHost), (.right, rightHost)] {
            var content = [NSViewController]()
            if state.arrangement.documents == side, !state.arrangement.stacked || state.documentsVisible {
                content.append(verticalTabsViewController)
            }
            if state.arrangement.navigator == side, !state.arrangement.stacked || state.navigatorVisible {
                content.append(rightSidebarViewController)
            }
            host.show(content, in: windowID, tabsFraction: fraction)
        }
    }

    private func applyStoreState(syncRightSidebarMode: Bool = true) {
        applyChromeLayout(syncRightSidebarMode: syncRightSidebarMode)
    }

    private var collapseStateDiffersFromStore: Bool {
        let state = chromeLayoutState()
        return leftItem.isCollapsed == state.visible(on: .left)
            || rightItem.isCollapsed == state.visible(on: .right)
    }

    private func applyCollapseStateFromStore(animated: Bool) {
        let state = chromeLayoutState()
        let leftShouldCollapse = !state.visible(on: .left)
        let rightShouldCollapse = !state.visible(on: .right)
        if leftItem.isCollapsed != leftShouldCollapse {
            if animated { leftItem.animator().isCollapsed = leftShouldCollapse }
            else { leftItem.isCollapsed = leftShouldCollapse }
        }
        if rightItem.isCollapsed != rightShouldCollapse {
            if animated { rightItem.animator().isCollapsed = rightShouldCollapse }
            else { rightItem.isCollapsed = rightShouldCollapse }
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
        let state = chromeLayoutState()
        let targetLeft = state.width(on: .left)
        let targetRight = state.width(on: .right)
        let total = splitView.bounds.width
        let dividerCount = CGFloat((targetLeft == nil ? 0 : 1) + (targetRight == nil ? 0 : 1))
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
        let leftWidth = leftItem?.isCollapsed == true ? nil : splitView.arrangedSubviews[safe: 0]?.frame.width
        let rightWidth = rightItem?.isCollapsed == true ? nil : splitView.arrangedSubviews[safe: 2]?.frame.width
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

    private func syncSidebarVisibilityFromSplitView() {
        guard !isApplyingChromeLayout, !isApplyingSidebarWidths, appliedChromeLayoutState != nil,
              documentStore.sessionCount(in: windowID) > 0 else { return }
        let state = chromeLayoutState()
        func visible(_ side: NavigatorPosition) -> Bool {
            !(side == .left ? leftItem! : rightItem!).isCollapsed
        }
        let navigator = visible(state.arrangement.navigator)
        if state.arrangement.stacked {
            if navigator != state.visible(on: state.arrangement.navigator) {
                documentStore.setBothSidebarsVisible(navigator, in: windowID)
            }
            return
        }
        let documents = visible(state.arrangement.documents)
        if documents != state.documentsVisible {
            documentStore.setLeftSidebarVisible(documents, in: windowID)
        }
        if navigator != state.navigatorVisible {
            documentStore.setRightSidebarVisible(navigator, in: windowID)
        }
    }

    func refreshChromeColors() {
        applyChromeColors()
        documentPreview.refreshChromeColors()
        verticalTabsViewController.refreshChromeColors()
        readerWorkspaceViewController.refreshThemeAppearance()
        rightSidebarViewController.refreshChromeColors()
        titlebarTabsController.refreshChromeColors()
    }

    func showFindBar(scope: SearchScope? = nil) {
        readerWorkspaceViewController.showFindBar(scope: scope)
        syncFindStatus()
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
        let chooseSplitDocument: (UUID) -> Bool = { [weak self] sessionID in
            self?.readerWorkspaceViewController.chooseTabForSplit(sessionID) == true
        }
        verticalTabsViewController.onChooseSplitDocument = chooseSplitDocument
        titlebarTabsController.onChooseSplitDocument = chooseSplitDocument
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
        readerWorkspaceViewController.floatingOutlineViewController.sidebarOutline = rightSidebarViewController.outlineViewController
        rightSidebarViewController.outlineViewController.onNavigationRequested = { [weak self] request in
            _ = self?.readerWorkspaceViewController.navigate(to: request)
        }
        rightSidebarViewController.outlineViewController.onQuickNavigationEnded = { [weak self] in
            self?.readerWorkspaceViewController.focusActiveReader()
        }
        rightSidebarViewController.pagesGrid.onPageSelected = { [weak self] index in
            guard let workspace = self?.readerWorkspaceViewController, workspace.goToPage(index) else { return }
            workspace.focusActiveReader()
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
            readerWorkspaceViewController.focusActiveReader()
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
        guard let workspace = documentStore.windowWorkspace(for: windowID) else { return }
        // All-open results belong to tabs. A comparison pane has its own reading session.
        let allOpen = workspace.searchScope == .allOpen
        func showsMatch(_ pane: ReaderPane) -> Bool {
            let id = workspace.activeGroup?.sessionIDsByPane[pane]
            return (allOpen ? documentStore.publicSessionID(for: id, in: workspace) : id) == match.sessionID
        }
        let visiblePane = showsMatch(workspace.focusedPane) ? workspace.focusedPane
            : workspace.paneIDs.first(where: showsMatch)
        let alreadyShowingMatch = visiblePane != nil

        // Skip redundant activate for same-session find-next; store notify was wiping
        // search table selection under the full chrome observer graph.
        if let visiblePane {
            if visiblePane != workspace.focusedPane {
                if workspace.activeGroup?.zoomedPane != nil { documentStore.togglePaneZoom(in: windowID) }
                documentStore.setFocusedPane(visiblePane, in: windowID)
            }
        } else {
            readerWorkspaceViewController.activeReaderViewController()
                .recordCurrentPositionForNavigation()
            let targetPane = workspace.isSplitEnabled ? workspace.focusedPane : nil
            documentStore.activate(sessionID: match.sessionID, in: windowID, targetPane: targetPane)
        }
        let reader = readerWorkspaceViewController.activeReaderViewController()
        switch match.location {
        case .chapter(let index):
            reader.epubReader?.select(chapter: index, range: match.textRange, recordHistory: alreadyShowingMatch)
        case .page:
            guard let selection = documentStore.searchSelection(for: match) else { return }
            reader.go(to: selection, recordHistory: alreadyShowingMatch)
        }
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
        documentStore.updateHighlightColor(color, forHighlightGroup: group.groupID, in: sessionID,
                                           appearance: view.effectiveAppearance)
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
