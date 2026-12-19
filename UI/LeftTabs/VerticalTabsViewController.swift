import AppKit

private final class TabsListDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class TabsListScrollView: NSScrollView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === documentView || hit === contentView ? self : hit
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1,
              let window,
              window.isMovable,
              !window.styleMask.contains(.fullScreen) else {
            super.mouseDown(with: event)
            return
        }
        window.performDrag(with: event)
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
        acceptedPayload(from: sender) == nil ? [] : .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        acceptedPayload(from: sender) == nil ? [] : .move
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptedPayload(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = acceptedPayload(from: sender) else { return false }
        return onMoveTab?(payload) == true
    }

    private func acceptedPayload(from sender: NSDraggingInfo) -> TabDragPayload? {
        guard let destinationWindowID,
              let payload = TabDragPayload.read(from: sender.draggingPasteboard),
              payload.sourceWindowID != destinationWindowID else { return nil }
        return payload
    }
}

final class VerticalTabsViewController: NSViewController {
    let documentStore: DocumentStore
    let windowID: UUID
    var onCloseSessionRequested: ((UUID) -> Void)?
    var onChooseSplitDocument: ((UUID) -> Bool)?
    var onAlternateSessionActivationRequested: ((UUID) -> Void)?
    var onRevealInFinderRequested: ((UUID) -> Void)?
    var onOpenWithMenuRequested: ((UUID) -> NSMenu?)?
    private lazy var workspaceFooter = WorkspaceSelectorView(documentStore: documentStore, windowID: windowID, style: .sidebarFooter)
    var onWindowActivationRequested: ((UUID) -> Void)? {
        get { workspaceFooter.onWindowActivationRequested }
        set { workspaceFooter.onWindowActivationRequested = newValue }
    }
    private var usesWindowMaterial = false
    private let emptyStateView = EmptyStateView(
        title: L10n.text("No Documents Open", "尚未打开文档"),
        detail: L10n.text("Press ⌘O to open a PDF", "按 ⌘O 打开 PDF")
    )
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
            self?.handleDroppedTab(payload) == true
        }
        container.applySurface()
        container.allowsWindowDragFromBackground = true
        container.layer?.masksToBounds = true

        emptyStateView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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

        for view in [emptyStateView, listScrollView, workspaceFooter] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        let pinned: [NSLayoutConstraint] = [
            workspaceFooter.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            workspaceFooter.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            workspaceFooter.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),

            emptyStateView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            emptyStateView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            emptyStateView.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 4),

            listScrollView.bottomAnchor.constraint(equalTo: workspaceFooter.topAnchor, constant: -10),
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
        if needsRevealActiveTab, !listScrollView.isHidden, let selectedView = selectedTabItemView() {
            selectedView.scrollToVisible(selectedView.bounds)
            needsRevealActiveTab = false
        }
    }

    func tabItemView(for sessionID: UUID) -> NSView? {
        guard isViewLoaded,
              let tabSessionID = documentStore.publicSessionID(
                forDisplayedSessionID: sessionID, in: windowID
              ) else { return nil }
        return listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .first { $0.sessionID == tabSessionID }
    }

    func presentationItems() -> [(id: String, view: NSView)] {
        guard isViewLoaded else { return [] }
        let tabs = listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .map { (id: "pdf:" + $0.sessionID.uuidString, view: $0 as NSView) }
        return tabs + workspaceFooter.presentationItems()
    }

    func revealActiveTabForTransition() {
        guard isViewLoaded else { return }
        // Reveal after the host has settled its viewport, including a reopened sidebar.
        needsRevealActiveTab = true
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        workspaceFooter.revealActiveIconForTransition()
    }

    func setUsesWindowMaterial(_ enabled: Bool) {
        guard usesWindowMaterial != enabled else { return }
        usesWindowMaterial = enabled
        (view as? SidebarMaterialView)?.usesWindowMaterial = enabled
        listStackView.arrangedSubviews.compactMap { $0 as? DocumentTabItemView }.forEach {
            $0.usesGlassSelection = enabled
        }
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            (view as? SidebarMaterialView)?.applySurface()
            workspaceFooter.refreshChromeColors()
            emptyStateView.refreshChromeColors()
            listStackView.arrangedSubviews
                .compactMap { $0 as? DocumentTabItemView }
                .forEach { $0.refreshChromeColors() }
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
        let noSessions = documentStore.sessions(in: windowID).isEmpty
        listScrollView.isHidden = noSessions
        emptyStateView.isHidden = !noSessions
        view.needsLayout = true
    }

    private func rebuildList() {
        guard isViewLoaded else { return }
        workspaceFooter.refresh()
        let fingerprint = TabsFingerprint.capture(from: documentStore, windowID: windowID)
        guard fingerprint != displayedTabsFingerprint else { return }
        let restoreTabFocus = listStackView.arrangedSubviews.contains {
            view.window?.firstResponder === $0
        }
        needsRevealActiveTab = fingerprint.activeSessionID != displayedTabsFingerprint?.activeSessionID
            || fingerprint.items.map(\.id) != displayedTabsFingerprint?.items.map(\.id)
        displayedTabsFingerprint = fingerprint

        let sessions = documentStore.sessions(in: windowID)
        let editingItem = listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .first(where: \.isEditing)
        if let editingItem, !sessions.contains(where: { $0.id == editingItem.sessionID }) {
            editingItem.finishEditing()
        }
        listStackView.arrangedSubviews.forEach { subview in
            listStackView.removeArrangedSubview(subview)
            if subview !== editingItem { subview.removeFromSuperview() }
        }

        let selectedSessionIDs = documentStore.selectedSessionIDs(in: windowID)
        let continuousSessionIDs = documentStore.continuousReadingSessionIDs(in: windowID)
        let continuousSessionSet = Set(continuousSessionIDs)
        let continuousLeaderID = continuousSessionIDs.first
        let activeSessionID = fingerprint.activeSessionID

        for session in sessions {
            let itemView = editingItem.flatMap { $0.sessionID == session.id ? $0 : nil } ?? DocumentTabItemView(
                style: .sidebar,
                sessionID: session.id,
                title: session.title,
                filename: session.isBlank ? nil : session.url.lastPathComponent,
                isSelected: activeSessionID == session.id,
                isTabSelected: selectedSessionIDs.contains(session.id),
                isDirty: session.isDirty,
                isContinuousReadingMember: continuousSessionSet.contains(session.id),
                isContinuousReadingLeader: continuousLeaderID == session.id,
                canStartContinuousReading: { [weak self] in
                    guard let self else { return false }
                    return self.documentStore.canStartContinuousReadingFromSelection(in: self.windowID)
                },
                dragPayload: session.isBlank
                    ? nil
                    : TabDragPayload(sourceWindowID: windowID, sessionID: session.id),
                onSelect: { [weak self] sessionID, modifierFlags in
                    self?.handleSessionSelection(sessionID, modifierFlags: modifierFlags)
                },
                onAlternateSelect: { [weak self] sessionID in
                    self?.onAlternateSessionActivationRequested?(sessionID)
                },
                onClose: { [weak self] sessionID in
                    self?.onCloseSessionRequested?(sessionID)
                },
                onRename: { [weak self] sessionID, newTitle in
                    self?.documentStore.renameSession(newTitle, for: sessionID)
                },
                onContextMenu: { [weak self] sessionID in
                    self?.selectForContextMenuIfNeeded(sessionID)
                },
                onRevealInFinder: { [weak self] sessionID in
                    self?.onRevealInFinderRequested?(sessionID)
                },
                onOpenWithMenu: { [weak self] sessionID in
                    self?.onOpenWithMenuRequested?(sessionID)
                },
                onStartContinuousReading: { [weak self] _ in
                    guard let self else { return }
                    _ = self.documentStore.startContinuousReadingFromSelectedSessions(in: self.windowID)
                },
                onExitContinuousReading: { [weak self] _ in
                    guard let self else { return }
                    self.documentStore.stopContinuousReading(in: self.windowID)
                },
                onMoveToWorkspaceMenu: { [weak self] sessionID in
                    self?.workspaceFooter.moveMenu(for: sessionID)
                },
                onMoveToWindowMenu: { [weak self] sessionID in
                    self?.workspaceFooter.moveWindowMenu(for: sessionID)
                }
            )
            if itemView === editingItem {
                itemView.updateState(
                    isSelected: activeSessionID == session.id,
                    isTabSelected: selectedSessionIDs.contains(session.id),
                    isDirty: session.isDirty,
                    isContinuousReadingMember: continuousSessionSet.contains(session.id),
                    isContinuousReadingLeader: continuousLeaderID == session.id
                )
            }
            itemView.setPaneNumbers(fingerprint.paneNumbers[session.id] ?? [], focused: fingerprint.focusedNumber)
            itemView.usesGlassSelection = usesWindowMaterial
            itemView.translatesAutoresizingMaskIntoConstraints = false
            listStackView.addArrangedSubview(itemView)
            if itemView !== editingItem {
                let widthMatch = itemView.widthAnchor.constraint(equalTo: listStackView.widthAnchor)
                widthMatch.priority = .defaultHigh
                widthMatch.isActive = true
            }
        }
        if let editingItem, !sessions.contains(where: { $0.id == editingItem.sessionID }) {
            editingItem.removeFromSuperview()
        }

        if restoreTabFocus { view.window?.makeFirstResponder(selectedTabItemView()) }
        view.needsLayout = true
    }

    private func handleSessionSelection(_ sessionID: UUID, modifierFlags: NSEvent.ModifierFlags) {
        if modifierFlags.contains(.command) {
            documentStore.toggleSessionSelection(sessionID, in: windowID)
            return
        }
        if modifierFlags.contains(.shift) {
            documentStore.selectSessionRange(through: sessionID, in: windowID)
            return
        }
        if onChooseSplitDocument?(sessionID) == true { return }
        documentStore.activateTab(sessionID: sessionID, in: windowID)
    }

    private func selectForContextMenuIfNeeded(_ sessionID: UUID) {
        guard documentStore.selectedSessionIDs(in: windowID).contains(sessionID) == false else { return }
        documentStore.selectSessions([sessionID], in: windowID)
    }

    private func handleDroppedTab(_ payload: TabDragPayload) -> Bool {
        guard documentStore.moveSession(
            payload.sessionID,
            from: payload.sourceWindowID,
            to: windowID
        ) else { return false }
        view.window?.makeKeyAndOrderFront(nil)
        return true
    }

    private func setupEventMonitors() {
        // Double-click on a tab → rename
        let mouse = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRenameMouseEvent(event)
        }
        eventMonitors.append(mouse as Any)

        // Enter on selected tab → rename (macOS Finder convention)
        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRenameKeyEvent(event)
        }
        eventMonitors.append(key as Any)
    }

    private func handleRenameMouseEvent(_ event: NSEvent) -> NSEvent? {
        guard documentStore.isLeftSidebarVisible(in: windowID), !view.isHiddenOrHasHiddenAncestor,
              event.clickCount == 2,
              eventBelongsToOwnWindow(event),
              listScrollView.bounds.contains(listScrollView.convert(event.locationInWindow, from: nil)),
              let itemView = tabItemView(at: event.locationInWindow) else { return event }
        itemView.beginEditing()
        return nil
    }

    private func tabItemView(at locationInWindow: NSPoint) -> DocumentTabItemView? {
        listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .first { itemView in
                itemView.bounds.contains(itemView.convert(locationInWindow, from: nil))
            }
    }

    private func handleRenameKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard isPlainReturnKeyEvent(event) else { return event }
        guard documentStore.isLeftSidebarVisible(in: windowID), !view.isHiddenOrHasHiddenAncestor else { return event }
        guard eventBelongsToOwnWindow(event), let window = view.window else { return event }
        guard window.firstResponder is NSTextView == false else { return event }
        guard let selectedView = selectedTabItemView(),
              let responder = window.firstResponder as? NSView,
              responder === selectedView || responder.isDescendant(of: selectedView) else { return event }
        selectedView.scrollToVisible(selectedView.bounds)
        selectedView.beginEditing()
        return nil
    }

    private func isPlainReturnKeyEvent(_ event: NSEvent) -> Bool {
        guard event.characters == "\r" || event.characters == "\n" else { return false }
        return event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }

    private func selectedTabItemView() -> DocumentTabItemView? {
        listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .first { $0.isSelected }
    }

    private func eventBelongsToOwnWindow(_ event: NSEvent) -> Bool {
        guard let window = view.window else { return false }
        if let eventWindow = event.window {
            return eventWindow === window
        }
        return event.windowNumber == window.windowNumber
    }
}

#if DEBUG
extension VerticalTabsViewController {
    var testingEmptyStateVisible: Bool {
        emptyStateView.isHidden == false
    }

    var testingIsSelectedTabEditing: Bool {
        selectedTabItemView()?.testingIsEditing == true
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
        handleDroppedTab(payload)
    }

    var testingTabDragSourceHitTargets: [Bool] {
        listStackView.arrangedSubviews
            .compactMap { $0 as? DocumentTabItemView }
            .map { itemView in
                itemView.hitTest(NSPoint(x: itemView.frame.midX, y: itemView.frame.midY))
                    is TabDragSourceButton
            }
    }
}
#endif
