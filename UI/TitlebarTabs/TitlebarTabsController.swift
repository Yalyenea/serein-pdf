import AppKit

private final class TitlebarTabsScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    private let fade = CAGradientLayer()

    override func layout() {
        super.layout()
        onLayout?()
        updateEdges()
    }

    override func reflectScrolledClipView(_ cView: NSClipView) {
        super.reflectScrolledClipView(cView)
        updateEdges()
    }

    private func updateEdges() {
        guard let layer, let documentView, bounds.width > 0 else { return }
        let left = documentVisibleRect.minX > 0.5
        let right = documentVisibleRect.maxX < documentView.bounds.width - 0.5
        guard left || right else {
            layer.mask = nil
            return
        }
        let opaque = NSColor.black.cgColor
        let faded = NSColor.black.withAlphaComponent(0.25).cgColor
        let edge = min(0.5, 12 / bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [left ? faded : opaque, opaque, opaque, right ? faded : opaque]
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        layer.mask = fade
        CATransaction.commit()
    }
}

private final class TitlebarTabsContainerView: NSView {
    var destinationWindowID: UUID?
    var onMoveTab: ((TabDragPayload) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([TabDragPayload.pasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        TabDropSupport.dragOperation(for: sender, destinationWindowID: destinationWindowID)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        TabDropSupport.dragOperation(for: sender, destinationWindowID: destinationWindowID)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        TabDropSupport.acceptedPayload(from: sender, destinationWindowID: destinationWindowID) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        TabDropSupport.performDrop(from: sender, destinationWindowID: destinationWindowID, onMoveTab: onMoveTab)
    }
}

final class TitlebarTabsController: NSViewController, NSWindowDelegate {
    static let defaultStripSize = NSSize(width: 760, height: TabChrome.titlebarHeight)
    private static let hiddenStripSize = NSSize(width: 1, height: 1)

    let documentStore: DocumentStore
    let windowID: UUID
    private(set) lazy var coordinator = TabListCoordinator(owner: self, documentStore: documentStore, windowID: windowID)

    var onCloseSessionRequested: ((UUID) -> Void)? {
        get { coordinator.onCloseSessionRequested }
        set { coordinator.onCloseSessionRequested = newValue }
    }
    var onChooseSplitDocument: ((UUID) -> Bool)? {
        get { coordinator.onChooseSplitDocument }
        set { coordinator.onChooseSplitDocument = newValue }
    }
    var onAlternateSessionActivationRequested: ((UUID) -> Void)? {
        get { coordinator.onAlternateSessionActivationRequested }
        set { coordinator.onAlternateSessionActivationRequested = newValue }
    }
    var onRevealInFinderRequested: ((UUID) -> Void)? {
        get { coordinator.onRevealInFinderRequested }
        set { coordinator.onRevealInFinderRequested = newValue }
    }
    var onOpenWithMenuRequested: ((UUID) -> NSMenu?)? {
        get { coordinator.onOpenWithMenuRequested }
        set { coordinator.onOpenWithMenuRequested = newValue }
    }
    var onWindowActivationRequested: ((UUID) -> Void)? {
        get { coordinator.onWindowActivationRequested }
        set { coordinator.onWindowActivationRequested = newValue }
    }

    private let scrollView = TitlebarTabsScrollView()
    private let overflowButton = NSButton()
    private var overflowWidth: NSLayoutConstraint!
    private var overflow: CompactPalettePanel?
    private var overflowPicker: TabOverflowPickerController?
    private let stackView = NSStackView()
    var usesGlassSelection = false {
        didSet {
            guard oldValue != usesGlassSelection else { return }
            coordinator.tabItems(in: stackView).forEach { $0.usesGlassSelection = usesGlassSelection }
            overflow?.usesGlass = usesGlassSelection
        }
    }
    private let documentContainerView = NSView()
    private var isTabsStripVisible = true
    private var availableSize = TitlebarTabsController.defaultStripSize
    private var needsRevealActiveTab = false
    private var stripWidthConstraint: NSLayoutConstraint?
    private var stripHeightConstraint: NSLayoutConstraint?
    private var displayedTabsFingerprint: TabsFingerprint?
    nonisolated(unsafe) private var eventMonitors: [Any] = []

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = Self.defaultStripSize
    }

    convenience init(documentStore: DocumentStore) {
        self.init(documentStore: documentStore, windowID: documentStore.defaultWindowID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        rebuildTabs()
        setupEventMonitors()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        eventMonitors.forEach(NSEvent.removeMonitor)
    }

    override func loadView() {
        let container = TitlebarTabsContainerView()
        container.frame = NSRect(origin: .zero, size: Self.defaultStripSize)
        container.destinationWindowID = windowID
        container.onMoveTab = { [weak self] payload in
            guard let self else { return false }
            return self.coordinator.handleDroppedTab(payload, in: self.view.window)
        }
        container.wantsLayer = true
        container.layer?.masksToBounds = true

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 0
        stackView.translatesAutoresizingMaskIntoConstraints = false

        documentContainerView.wantsLayer = true
        documentContainerView.layer?.backgroundColor = NSColor.clear.cgColor
        documentContainerView.addSubview(stackView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentContainerView
        scrollView.wantsLayer = true
        scrollView.onLayout = { [weak self] in self?.revealActiveTabAfterViewportLayout() }
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(scrollView)
        overflowButton.identifier = .init("titlebarTabOverflow")
        overflowButton.isBordered = false
        overflowButton.imagePosition = .imageOnly
        overflowButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        overflowButton.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        overflowButton.target = self
        overflowButton.action = #selector(showOverflow)
        overflowButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(overflowButton)
        overflowWidth = overflowButton.widthAnchor.constraint(equalToConstant: 0)

        let stripWidthConstraint = container.widthAnchor.constraint(equalToConstant: Self.defaultStripSize.width)
        self.stripWidthConstraint = stripWidthConstraint
        let stripHeightConstraint = container.heightAnchor.constraint(equalToConstant: Self.defaultStripSize.height)
        self.stripHeightConstraint = stripHeightConstraint

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: overflowButton.leadingAnchor),
            overflowButton.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overflowButton.topAnchor.constraint(equalTo: container.topAnchor),
            overflowButton.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            overflowWidth,
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stripWidthConstraint,
            stripHeightConstraint,
            stackView.leadingAnchor.constraint(equalTo: documentContainerView.leadingAnchor),
            stackView.topAnchor.constraint(equalTo: documentContainerView.topAnchor),
            stackView.heightAnchor.constraint(equalTo: documentContainerView.heightAnchor),
        ])

        view = container
        applyChromeColors()
        applyVisibilityState()
    }

    func refreshChromeColors() {
        guard isViewLoaded else { return }
        applyChromeColors()
        coordinator.tabItems(in: stackView).forEach { $0.refreshChromeColors() }
    }

    func tabItemView(for sessionID: UUID) -> NSView? {
        guard isViewLoaded else { return nil }
        return coordinator.tabItemView(for: sessionID, in: stackView)
    }

    func presentationItems() -> [(id: String, view: NSView)] {
        guard isViewLoaded else { return [] }
        return coordinator.presentationItems(in: stackView)
    }

    func revealActiveTabForTransition() {
        guard isViewLoaded else { return }
        // The strip uses its visible viewport width to reveal an offscreen active tab.
        needsRevealActiveTab = true
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        revealActiveTabAfterViewportLayout()
    }

    private func applyChromeColors() {
        view.layer?.backgroundColor = NSColor.clear.cgColor
        let label = L10n.text("Show All Tabs", "显示所有标签页")
        overflowButton.toolTip = label
        overflowButton.setAccessibilityLabel(label)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            overflowButton.contentTintColor = NightModeStyle.secondaryTextColor
        }
        overflow?.appearance = view.effectiveAppearance
        overflow?.refreshSurface()
        overflowPicker?.refreshChromeColors()
    }

    @objc private func showOverflow() {
        guard let fingerprint = displayedTabsFingerprint, let owner = view.window else { return }
        if let overflow {
            overflow.close()
            return
        }
        let picker = TabOverflowPickerController()
        picker.onDismiss = { [weak self] in self?.overflow?.close() }
        picker.onMerge = { [weak self] in
            self?.overflow?.close()
            self?.coordinator.mergeSelection()
        }
        picker.onChoose = { [weak self] id, flags in
            guard let self else { return }
            if flags.contains(.option) || flags.intersection([.command, .shift]).isEmpty {
                self.overflow?.close()
            }
            if flags.contains(.option) {
                self.onAlternateSessionActivationRequested?(id)
            } else {
                self.coordinator.handleSessionSelection(id, modifierFlags: flags)
            }
        }
        picker.update(fingerprint, mergeCount: documentStore.selectedPDFSessionIDs(in: windowID).count)
        let panel = CompactPalettePanel(size: picker.preferredContentSize, title: overflowButton.toolTip ?? "",
                                        surface: picker.panel)
        overflow = panel
        overflowPicker = picker
        panel.level = owner.level
        panel.delegate = self
        panel.isMovableByWindowBackground = false
        panel.usesGlass = usesGlassSelection
        panel.appearance = view.effectiveAppearance
        picker.refreshChromeColors()
        let anchor = owner.convertToScreen(overflowButton.convert(overflowButton.bounds, to: nil))
        let frame = NSRect(x: anchor.maxX - panel.frame.width, y: anchor.minY - 7 - panel.frame.height,
                           width: panel.frame.width, height: panel.frame.height)
        panel.setFrame(panel.constrainFrameRect(frame, to: owner.screen), display: false)
        owner.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        picker.focusSearch()
    }

    func windowDidResignKey(_ notification: Notification) {
        overflow?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = overflow else { return }
        panel.delegate = nil
        panel.parent?.removeChildWindow(panel)
        overflow = nil
        overflowPicker = nil
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateDocumentContainerFrame()
    }

    private func revealActiveTabAfterViewportLayout() {
        updateDocumentContainerFrame()
        documentContainerView.layoutSubtreeIfNeeded()
        if needsRevealActiveTab, isTabsStripVisible,
           let selectedView = coordinator.selectedTabItemView(in: stackView) {
            selectedView.scrollToVisible(selectedView.bounds)
            needsRevealActiveTab = false
        }
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        let change = notification.documentStoreChange
        guard change.intersection([.content, .tabs, .annotations, .appearance]).isEmpty == false else { return }
        rebuildTabs()
        if change.contains(.appearance) { refreshChromeColors() }
    }

    private func rebuildTabs() {
        guard isViewLoaded else { return }

        let fingerprint = TabsFingerprint.capture(from: documentStore, windowID: windowID)
        guard fingerprint != displayedTabsFingerprint else {
            refreshPreferredStripSize()
            return
        }
        let restoreTabFocus = stackView.arrangedSubviews.contains {
            view.window?.firstResponder === $0
        }
        needsRevealActiveTab = fingerprint.activeSessionID != displayedTabsFingerprint?.activeSessionID
            || fingerprint.items.map(\.id) != displayedTabsFingerprint?.items.map(\.id)
        displayedTabsFingerprint = fingerprint
        overflowPicker?.update(fingerprint, mergeCount: documentStore.selectedPDFSessionIDs(in: windowID).count)

        coordinator.rebuildTabItems(
            in: stackView,
            style: .titlebar,
            fingerprint: fingerprint,
            usesGlassSelection: usesGlassSelection
        ) { itemView, _ in
            itemView.heightAnchor.constraint(equalTo: stackView.heightAnchor).isActive = true
        }

        updateDocumentContainerFrame()
        refreshPreferredStripSize()
        if restoreTabFocus {
            view.window?.makeFirstResponder(coordinator.selectedTabItemView(in: stackView))
        }
        scrollView.needsLayout = true
        view.needsLayout = true
    }

    // Preserve natural widths until the tabs no longer fit. Then size the
    // scrolling document to a whole number of tabs per viewport.
    private func fitTabs(to width: CGFloat) {
        let items = coordinator.tabItems(in: stackView)
        guard !items.isEmpty else { return }
        let preferred = items.map { $0.intrinsicContentSize.width }
        let crowded = preferred.reduce(0, +) > width
        let minimum = DocumentTabItemView.minimumTitlebarWidth
        let slots = min(CGFloat(items.count), max(1, floor(width / minimum)))
        let shared = max(minimum, width / slots)
        for (item, natural) in zip(items, preferred) {
            item.setTitlebarWidth(crowded ? shared : natural)
        }
    }

    private func updateDocumentContainerFrame() {
        let fittingWidth = stackView.fittingSize.width
        let contentWidth = max(scrollView.contentSize.width, fittingWidth)
        documentContainerView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: availableSize.height)
    }

    private func refreshPreferredStripSize() {
        let count = displayedTabsFingerprint?.items.count ?? 0
        // Test the full width first, so the button never causes its own overflow.
        let overflows = isTabsStripVisible && CGFloat(count) * DocumentTabItemView.minimumTitlebarWidth > availableSize.width
        overflowButton.isHidden = !overflows
        overflowWidth.constant = overflows ? min(TabChrome.toolbarButtonSize, availableSize.width) : 0
        if !overflows { overflow?.close() }
        let size: NSSize
        if isTabsStripVisible {
            fitTabs(to: availableSize.width - overflowWidth.constant)
            let fittingWidth = stackView.fittingSize.width
            let width = min(max(fittingWidth, Self.hiddenStripSize.width), availableSize.width)
            size = NSSize(width: width, height: availableSize.height)
        } else {
            size = Self.hiddenStripSize
        }
        let sizeChanged = preferredContentSize != size
        preferredContentSize = size
        stripWidthConstraint?.constant = size.width
        stripHeightConstraint?.constant = size.height
        view.frame.size = preferredContentSize
        if sizeChanged { view.invalidateIntrinsicContentSize() }
    }

    func setAvailableSize(width: CGFloat, height: CGFloat) {
        let size = NSSize(width: max(width, Self.hiddenStripSize.width), height: height)
        guard height > 0, availableSize != size else { return }
        availableSize = size
        guard isViewLoaded, isTabsStripVisible else { return }
        updateDocumentContainerFrame()
        needsRevealActiveTab = true
        refreshPreferredStripSize()
        scrollView.needsLayout = true
        view.needsLayout = true
    }

    func setTabsStripVisible(_ isVisible: Bool) {
        guard isTabsStripVisible != isVisible else { return }
        isTabsStripVisible = isVisible
        guard isViewLoaded else { return }
        needsRevealActiveTab = isVisible
        if isVisible { updateDocumentContainerFrame() }
        refreshPreferredStripSize()
        applyVisibilityState()
        scrollView.needsLayout = true
    }

    private func applyVisibilityState() {
        view.isHidden = !isTabsStripVisible
        scrollView.isHidden = !isTabsStripVisible
        view.frame.size = preferredContentSize
    }

    private var isRenameInteractionActive: Bool {
        isTabsStripVisible && documentStore.tabPresentationMode(in: windowID) == .horizontalTitlebar
    }

    private func setupEventMonitors() {
        let mouse = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.coordinator.handleRenameMouseEvent(
                event,
                isActive: self.isRenameInteractionActive,
                containerView: self.view,
                scrollView: self.scrollView,
                stackView: self.stackView
            )
        }
        eventMonitors.append(mouse as Any)

        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRenameKeyEvent(event)
        }
        eventMonitors.append(key as Any)
    }

    private func handleRenameKeyEvent(_ event: NSEvent) -> NSEvent? {
        coordinator.handleRenameKeyEvent(
            event,
            isActive: isRenameInteractionActive,
            containerView: view,
            stackView: stackView
        )
    }
}

#if DEBUG
extension TitlebarTabsController {
    var testingIsSelectedTabEditing: Bool {
        coordinator.selectedTabItemView(in: stackView)?.testingIsEditing == true
    }

    func testingHandleRenameKeyEvent(_ event: NSEvent) -> NSEvent? {
        handleRenameKeyEvent(event)
    }

    func testingMoveTab(_ payload: TabDragPayload) -> Bool {
        coordinator.handleDroppedTab(payload, in: view.window)
    }

    var testingTabDragSourceHitTargets: [Bool] {
        coordinator.testingTabDragSourceHitTargets(in: stackView)
    }
}
#endif
