import AppKit

private final class TabsListDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class TabsListScrollView: NSScrollView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // Let the sidebar background handle dragging below the last tab.
        return hit === documentView || hit === contentView ? nil : hit
    }
}

private final class CollapsibleContainerView: SidebarMaterialView {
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

    override var fittingSize: NSSize {
        NSSize(width: 1, height: super.fittingSize.height)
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

final class VerticalTabsViewController: NSViewController {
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

    private var usesWindowMaterial = false
    private let listStackView = NSStackView()
    private let listScrollView = TabsListScrollView()
    private let listDocumentView = TabsListDocumentView()
    private var needsRevealActiveTab = false
    private var displayedTabsFingerprint: TabsFingerprint?
    nonisolated(unsafe) private var eventMonitors: [Any] = []

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Documents", "文档")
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
        rebuildList()
        applyEmptyState()
        setupEventMonitors()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        eventMonitors.forEach(NSEvent.removeMonitor)
    }

    override func loadView() {
        let container = CollapsibleContainerView()
        container.destinationWindowID = windowID
        container.onMoveTab = { [weak self] payload in
            guard let self else { return false }
            return self.coordinator.handleDroppedTab(payload, in: self.view.window)
        }
        container.applySurface()
        container.allowsWindowDragFromBackground = true
        container.layer?.masksToBounds = true

        listStackView.orientation = .vertical
        listStackView.alignment = .leading
        listStackView.spacing = 0
        listStackView.translatesAutoresizingMaskIntoConstraints = false
        listStackView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        listDocumentView.addSubview(listStackView)
        listScrollView.drawsBackground = false
        listScrollView.borderType = .noBorder
        listScrollView.hasVerticalScroller = true
        listScrollView.hasHorizontalScroller = false
        listScrollView.scrollerStyle = .overlay
        listScrollView.autohidesScrollers = true
        listScrollView.documentView = listDocumentView
        // The collapsed document view can be narrower than a tab's close button.
        let listWidth = listStackView.widthAnchor.constraint(equalTo: listDocumentView.widthAnchor)
        listWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            listStackView.leadingAnchor.constraint(equalTo: listDocumentView.leadingAnchor),
            listWidth,
            listStackView.topAnchor.constraint(equalTo: listDocumentView.topAnchor),
        ])

        listScrollView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(listScrollView)
        let pinned: [NSLayoutConstraint] = [
            listScrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            listScrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 7),
            listScrollView.trailingAnchor.constraint(
                equalTo: container.trailingAnchor, constant: -7),
            listScrollView.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 6),
        ]
        pinned.forEach { $0.priority = .defaultHigh }
        NSLayoutConstraint.activate(pinned)

        view = container
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        listDocumentView.frame.size = NSSize(
            width: listScrollView.contentSize.width,
            height: listStackView.fittingSize.height
        )
        listDocumentView.layoutSubtreeIfNeeded()
        if needsRevealActiveTab, !listScrollView.isHidden,
           let selectedView = coordinator.selectedTabItemView(in: listStackView) {
            selectedView.scrollToVisible(selectedView.bounds)
            needsRevealActiveTab = false
        }
    }

    func tabItemView(for sessionID: UUID) -> NSView? {
        guard isViewLoaded else { return nil }
        return coordinator.tabItemView(for: sessionID, in: listStackView)
    }

    func presentationItems() -> [(id: String, view: NSView)] {
        guard isViewLoaded else { return [] }
        return coordinator.presentationItems(in: listStackView)
    }

    func revealActiveTabForTransition() {
        guard isViewLoaded else { return }
        // Reveal after the host has settled its viewport, including a reopened sidebar.
        needsRevealActiveTab = true
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    func setUsesWindowMaterial(_ enabled: Bool) {
        guard usesWindowMaterial != enabled else { return }
        usesWindowMaterial = enabled
        (view as? SidebarMaterialView)?.usesWindowMaterial = enabled
        coordinator.tabItems(in: listStackView).forEach { $0.usesGlassSelection = enabled }
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            (view as? SidebarMaterialView)?.applySurface()
            coordinator.tabItems(in: listStackView).forEach { $0.refreshChromeColors() }
        }
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        let change = notification.documentStoreChange
        guard notification.affects(windowID: windowID) else { return }
        guard change.intersection([.content, .tabs, .annotations, .appearance]).isEmpty == false else {
            return
        }
        rebuildList()
        applyEmptyState()
        if change.contains(.appearance) { refreshChromeColors() }
    }

    private func applyEmptyState() {
        listScrollView.isHidden = documentStore.sessionCount(in: windowID) == 0
        view.needsLayout = true
    }

    private func rebuildList() {
        guard isViewLoaded else { return }
        let fingerprint = TabsFingerprint.capture(from: documentStore, windowID: windowID)
        guard fingerprint != displayedTabsFingerprint else { return }
        let restoreTabFocus = listStackView.arrangedSubviews.contains {
            view.window?.firstResponder === $0
        }
        needsRevealActiveTab = fingerprint.activeSessionID != displayedTabsFingerprint?.activeSessionID
            || fingerprint.items.map(\.id) != displayedTabsFingerprint?.items.map(\.id)
        displayedTabsFingerprint = fingerprint

        coordinator.rebuildTabItems(
            in: listStackView,
            style: .sidebar,
            fingerprint: fingerprint,
            usesGlassSelection: usesWindowMaterial
        ) { itemView, isReusedEditingItem in
            if !isReusedEditingItem {
                let widthMatch = itemView.widthAnchor.constraint(equalTo: listStackView.widthAnchor)
                widthMatch.priority = .defaultHigh
                widthMatch.isActive = true
            }
        }

        if restoreTabFocus {
            view.window?.makeFirstResponder(coordinator.selectedTabItemView(in: listStackView))
        }
        view.needsLayout = true
    }

    private func setupEventMonitors() {
        let mouse = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRenameMouseEvent(event)
        }
        eventMonitors.append(mouse as Any)

        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRenameKeyEvent(event)
        }
        eventMonitors.append(key as Any)
    }

    private func handleRenameMouseEvent(_ event: NSEvent) -> NSEvent? {
        coordinator.handleRenameMouseEvent(
            event,
            isActive: documentStore.isLeftSidebarVisible(in: windowID),
            containerView: view,
            scrollView: listScrollView,
            stackView: listStackView
        )
    }

    private func handleRenameKeyEvent(_ event: NSEvent) -> NSEvent? {
        coordinator.handleRenameKeyEvent(
            event,
            isActive: documentStore.isLeftSidebarVisible(in: windowID),
            containerView: view,
            stackView: listStackView
        )
    }
}

#if DEBUG
extension VerticalTabsViewController {
    var testingTabListHidden: Bool { listScrollView.isHidden }

    var testingIsSelectedTabEditing: Bool {
        coordinator.selectedTabItemView(in: listStackView)?.testingIsEditing == true
    }

    func testingHandleRenameKeyEvent(_ event: NSEvent) -> NSEvent? {
        handleRenameKeyEvent(event)
    }

    func testingHandleRenameMouseEvent(_ event: NSEvent) -> NSEvent? {
        handleRenameMouseEvent(event)
    }

    var testingWindowDragBackgroundView: NSView? {
        (view as? SidebarMaterialView)?.testingBackgroundView
    }

    func testingMoveTab(_ payload: TabDragPayload) -> Bool {
        coordinator.handleDroppedTab(payload, in: view.window)
    }

    var testingTabDragSourceHitTargets: [Bool] {
        coordinator.testingTabDragSourceHitTargets(in: listStackView)
    }
}
#endif
