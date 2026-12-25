import AppKit
import PDFKit

private final class ReaderPaneFocusMark: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ReaderPaneDropPreviewView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ReaderPaneHostView: WorkspacePanelView {
    private enum DragOperation {
        case tab(TabDragPayload)
        case pane(PaneDragPayload)
    }

    let focusMark = ReaderPaneFocusMark()
    private let dropPreviewView = ReaderPaneDropPreviewView()
    var onEvaluateTabDrop: ((TabDragPayload, NSPoint, NSRect) -> ReaderPaneDropZone?)?
    var onPerformTabDrop: ((TabDragPayload, ReaderPaneDropZone) -> Bool)?
    var onEvaluatePaneDrop: ((PaneDragPayload, NSPoint, NSRect) -> ReaderPaneDropZone?)?
    var onPerformPaneDrop: ((PaneDragPayload, ReaderPaneDropZone) -> Bool)?
    private var activeDropZone: ReaderPaneDropZone?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    override func layout() {
        super.layout()
        if let activeDropZone {
            dropPreviewView.frame = ReaderPaneGeometry.dropPreviewRect(for: activeDropZone, in: bounds)
        }
    }

    func installOverlays() {
        registerForDraggedTypes([TabDragPayload.pasteboardType, PaneDragPayload.pasteboardType])

        dropPreviewView.identifier = .init("readerPaneDropPreview")
        dropPreviewView.wantsLayer = true
        dropPreviewView.layer?.cornerCurve = .continuous
        dropPreviewView.layer?.cornerRadius = 10
        dropPreviewView.layer?.borderWidth = 1
        dropPreviewView.isHidden = true
        dropPreviewView.setAccessibilityElement(false)
        addSubview(dropPreviewView)

        focusMark.identifier = .init("readerPaneFocusMark")
        focusMark.translatesAutoresizingMaskIntoConstraints = false
        focusMark.wantsLayer = true
        focusMark.layer?.cornerRadius = 1.5
        focusMark.isHidden = true
        focusMark.setAccessibilityElement(false)
        addSubview(focusMark)
        NSLayoutConstraint.activate([
            focusMark.widthAnchor.constraint(equalToConstant: 24),
            focusMark.heightAnchor.constraint(equalToConstant: 3),
            focusMark.centerXAnchor.constraint(equalTo: centerXAnchor),
            focusMark.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        refreshAppearance()
    }

    func refreshAppearance() {
        refreshChromeColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            focusMark.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.42).cgColor
            dropPreviewView.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.08).cgColor
            dropPreviewView.layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.28).cgColor
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropPreview(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropPreview(for: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropZone(nil)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setDropZone(nil)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        resolvedDrop(for: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { setDropZone(nil) }
        guard let (operation, zone) = resolvedDrop(for: sender) else { return false }
        switch operation {
        case let .tab(payload):
            return onPerformTabDrop?(payload, zone) ?? false
        case let .pane(payload):
            return onPerformPaneDrop?(payload, zone) ?? false
        }
    }

    private func resolvedDrop(for sender: NSDraggingInfo) -> (DragOperation, ReaderPaneDropZone)? {
        let point = convert(sender.draggingLocation, from: nil)
        if let payload = PaneDragPayload.read(from: sender.draggingPasteboard),
           let zone = onEvaluatePaneDrop?(payload, point, bounds) {
            return (.pane(payload), zone)
        }
        if let payload = TabDragPayload.read(from: sender.draggingPasteboard),
           let zone = onEvaluateTabDrop?(payload, point, bounds) {
            return (.tab(payload), zone)
        }
        return nil
    }

    private func updateDropPreview(for sender: NSDraggingInfo) -> NSDragOperation {
        guard let (_, zone) = resolvedDrop(for: sender) else {
            setDropZone(nil)
            return []
        }
        setDropZone(zone)
        return .move
    }

    private func setDropZone(_ zone: ReaderPaneDropZone?) {
        guard activeDropZone != zone || dropPreviewView.isHidden == (zone != nil) else { return }
        let wasHidden = dropPreviewView.isHidden
        activeDropZone = zone
        let shouldAnimate = window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let zone {
            let targetFrame = ReaderPaneGeometry.dropPreviewRect(for: zone, in: bounds)
            if wasHidden {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                dropPreviewView.frame = targetFrame
                dropPreviewView.alphaValue = shouldAnimate ? 0 : 1
                dropPreviewView.isHidden = false
                CATransaction.commit()
                if shouldAnimate {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.12
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        dropPreviewView.animator().alphaValue = 1
                    }
                }
            } else if shouldAnimate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                    dropPreviewView.animator().frame = targetFrame
                }
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                dropPreviewView.frame = targetFrame
                CATransaction.commit()
            }
        } else if shouldAnimate && !wasHidden {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.10
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                dropPreviewView.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.activeDropZone == nil else { return }
                    self.dropPreviewView.isHidden = true
                    self.dropPreviewView.alphaValue = 1
                }
            })
        } else {
            dropPreviewView.isHidden = true
            dropPreviewView.alphaValue = 1
        }
    }
}

private final class ReaderWorkspaceContainerView: NSView {
    override var isFlipped: Bool { true }
}

final class ReaderWorkspaceViewController: NSViewController, NSPopoverDelegate {
    static var paneZoomAnimationDuration: TimeInterval = 0.22
    let documentStore: DocumentStore
    let windowID: UUID
    let floatingOutlineViewController: FloatingOutlineViewController
    var onFocusedReaderDidChange: ((PDFView) -> Void)?
    var readersDidChange: (() -> Void)?
    var onOverviewPresentationDidChange: (() -> Void)?
    var isOverviewPresentationActive: Bool { !overviewPaneIDs.isEmpty }
    private(set) var isReadingFocusModeEnabled = false
    private(set) var isPresentationEnabled = false
    private(set) var readingFocusSettingsOverride: ReadingFocusSettings?

    var readingFocusSettings: ReadingFocusSettings {
        readingFocusSettingsOverride ?? documentStore.appConfiguration.reader.readingFocus
    }

    var allReaderViewControllers: [ReaderViewController] {
        orderedPaneIDs.compactMap { readers[$0] }
    }

    var primaryReaderViewController: ReaderViewController {
        loadViewIfNeeded()
        return readers[orderedPaneIDs[0]]!
    }

    private var readers: [ReaderPane: ReaderViewController] = [:]
    private var hosts: [ReaderPane: ReaderPaneHostView] = [:]
    private var splitHosts: [UUID: ReaderSplitHostView] = [:]
    private var orderedPaneIDs: [ReaderPane] = []
    private var recentFocus: [ReaderPane] = []
    private let surface = NSView()
    private let panel = ReaderWorkspaceContainerView()
    private let outlineTrailingInset: CGFloat = 14
    private var paneStyle: AppConfiguration.PaneStyle = .compact
    private var panelLeading: NSLayoutConstraint!
    private var panelTrailing: NSLayoutConstraint!
    private var panelBottom: NSLayoutConstraint!
    private var topToWindow: NSLayoutConstraint!
    private var topToTitlebar: NSLayoutConstraint!
    private let contentContainer = ReaderWorkspaceContainerView()
    private let zoomContainer = ReaderWorkspaceContainerView()
    private var renderedRoot: NSView?
    private var rootConstraints: [NSLayoutConstraint] = []
    private var zoomConstraints: [NSLayoutConstraint] = []
    private var splitPicker: SplitDocumentPickerView?
    private var appliedLayout: ReaderLayoutNode?
    private var appliedGroupID: UUID?
    private var appliedZoomedPane: ReaderPane?
    private var zoomAnimationGeneration = 0
    private var appliedFocusedPane: ReaderPane?
    private var appliedSearchSource: SearchSnapshotSource?
    private var appliedReadingFocusSettings: ReadingFocusSettings?
    private var isSynchronizingFromStore = false
    private var dividerReadingPositions: [ReaderPane: ReadingPosition] = [:]
    private var overviewPaneIDs: Set<ReaderPane> = []
    private var readingFocusControlsPopover: NSPopover?
    private weak var readingFocusControlsReader: ReaderViewController?
    private var floatingOutlineWidthConstraint: NSLayoutConstraint!
    private var floatingOutlineHeightConstraint: NSLayoutConstraint!

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        self.floatingOutlineViewController = FloatingOutlineViewController(documentStore: documentStore, windowID: windowID)
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Reader", "阅读器")
        addChild(floatingOutlineViewController)
        floatingOutlineViewController.preferredSizeDidChange = { [weak self] _ in self?.applyFloatingOutlineSize() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        // Restored splits bind their PDFs before the window supplies its first frame.
        let initialLayout = documentStore.readerLayout(in: windowID) ?? .pane(.primary)
        surface.setFrameSize(ReaderPaneGeometry.minimumSize(for: initialLayout))
        panel.wantsLayer = true
        for child in [contentContainer, zoomContainer] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
                child.topAnchor.constraint(equalTo: panel.topAnchor),
                child.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            ])
        }
        zoomContainer.isHidden = true
        let outline = floatingOutlineViewController.view
        outline.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(outline)
        floatingOutlineWidthConstraint = outline.widthAnchor.constraint(equalToConstant: 28)
        floatingOutlineHeightConstraint = outline.heightAnchor.constraint(equalToConstant: 56)
        NSLayoutConstraint.activate([
            outline.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -outlineTrailingInset),
            outline.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
            floatingOutlineWidthConstraint, floatingOutlineHeightConstraint,
        ])
        surface.wantsLayer = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(panel)
        topToWindow = panel.topAnchor.constraint(equalTo: surface.topAnchor)
        topToTitlebar = panel.topAnchor.constraint(equalTo: surface.safeAreaLayoutGuide.topAnchor)
        panelLeading = panel.leadingAnchor.constraint(equalTo: surface.leadingAnchor)
        panelTrailing = panel.trailingAnchor.constraint(equalTo: surface.trailingAnchor)
        panelBottom = panel.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        NSLayoutConstraint.activate([panelLeading, panelTrailing, panelBottom, topToWindow])
        surface.layoutSubtreeIfNeeded()
        view = surface
    }

    func setPanelLayout(showsTitlebar: Bool, style: AppConfiguration.PaneStyle) {
        loadViewIfNeeded()
        let inset = style.panelInset
        panelLeading.constant = inset
        panelTrailing.constant = -inset
        panelBottom.constant = -inset
        (showsTitlebar ? topToWindow : topToTitlebar).isActive = false
        topToWindow.constant = inset
        topToTitlebar.constant = TabChrome.headerSpacing
        (showsTitlebar ? topToTitlebar : topToWindow).isActive = true
        guard paneStyle != style else { return }
        paneStyle = style
        hosts.values.forEach { $0.apply(style) }
        splitPicker?.apply(style)
        if let appliedLayout { updateSplitGeometry(for: appliedLayout) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        floatingOutlineViewController.onNavigationRequested = { [weak self] request in _ = self?.navigate(to: request) }
        floatingOutlineViewController.onQuickNavigationEnded = { [weak self] in self?.focusActiveReader() }
        NotificationCenter.default.addObserver(self, selector: #selector(handleDocumentStoreDidChange),
                                               name: .documentStoreDidChange, object: documentStore)
        syncFromStore()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        renderedRoot?.frame = contentContainer.bounds
        if let pane = appliedZoomedPane { hosts[pane]?.frame = zoomContainer.bounds }
        applyFloatingOutlineSize()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    func activeReaderViewController() -> ReaderViewController {
        loadViewIfNeeded()
        return readers[documentStore.focusedPane(in: windowID)] ?? primaryReaderViewController
    }

    func readerViewController(for pane: ReaderPane) -> ReaderViewController? { readers[pane] }

    func setPresentationEnabled(_ enabled: Bool) {
        if enabled { cancelSplitPicker() }
        isPresentationEnabled = enabled
        allReaderViewControllers.forEach { $0.setPresentationEnabled(enabled) }
        updateFocusMark()
        updateFloatingOutlineSuppression()
    }

    func focusActiveReader() {
        view.window?.makeFirstResponder(activeReaderViewController().pdfView)
    }

    @discardableResult
    func focusPane(direction: ReaderPaneDirection) -> Bool {
        guard let layout = documentStore.readerLayout(in: windowID),
              let target = ReaderPaneGeometry.neighbour(
                from: documentStore.focusedPane(in: windowID), direction: direction,
                frames: paneFrames(for: layout), recentFocus: recentFocus
              ) else { return false }
        if documentStore.zoomedPane(in: windowID) != nil { documentStore.togglePaneZoom(in: windowID) }
        documentStore.setFocusedPane(target, in: windowID)
        focusActiveReader()
        return true
    }

    @discardableResult
    func swapFocusedPane(direction: ReaderPaneDirection) -> Bool {
        guard let layout = documentStore.readerLayout(in: windowID),
              layout.paneIDs.count > 1 else { return false }
        let focused = documentStore.focusedPane(in: windowID)
        guard let target = ReaderPaneGeometry.neighbour(
            from: focused, direction: direction,
            frames: paneFrames(for: layout), recentFocus: recentFocus
        ) else { return false }
        flushPendingReadingPositions()
        guard documentStore.movePane(focused, onto: target, zone: .center, in: windowID) else { return false }
        focusActiveReader()
        return true
    }

    func togglePaneZoom(for pane: ReaderPane? = nil) {
        if let pane, documentStore.focusedPane(in: windowID) != pane {
            documentStore.setFocusedPane(pane, in: windowID)
        }
        flushPendingReadingPositions()
        documentStore.togglePaneZoom(in: windowID)
        focusActiveReader()
    }

    func equalizeSplitRatios() {
        flushPendingReadingPositions()
        documentStore.equalizeSplitRatios(in: windowID)
    }

    @discardableResult
    func closePane(_ pane: ReaderPane) -> Bool {
        flushPendingReadingPositions()
        let closed = documentStore.closePane(pane, in: windowID)
        if closed { focusActiveReader() }
        return closed
    }

    @discardableResult
    func closeFocusedPane() -> Bool {
        flushPendingReadingPositions()
        let closed = documentStore.closePane(documentStore.focusedPane(in: windowID), in: windowID)
        if closed { focusActiveReader() }
        return closed
    }

    func exitSplit() {
        guard documentStore.isSplitEnabled(in: windowID) else { return }
        flushPendingReadingPositions()
        documentStore.setSplitEnabled(false, in: windowID)
        focusActiveReader()
    }

    func canSplitPane(_ pane: ReaderPane? = nil, layout: ReaderSplitLayout) -> Bool {
        loadViewIfNeeded()
        view.layoutSubtreeIfNeeded()
        guard let tree = documentStore.readerLayout(in: windowID),
              let frame = paneFrames(for: tree)[pane ?? documentStore.focusedPane(in: windowID)] else { return false }
        return ReaderPaneGeometry.canSplit(frame.size, layout: layout, divider: paneStyle.readerDividerThickness)
    }

    func showSplitPicker(layout: ReaderSplitLayout) {
        guard !isPresentationEnabled, canSplitPane(layout: layout),
              let source = documentStore.activeSession(in: windowID), !source.isBlank else {
            NSSound.beep()
            return
        }
        flushPendingReadingPositions()
        let picker = SplitDocumentPickerView(source: source, direction: layout,
                                            open: documentStore.sessions(in: windowID),
                                            recent: documentStore.recentDocumentURLs)
        picker.apply(paneStyle)
        picker.onCancel = { [weak self] in self?.cancelSplitPicker() }
        picker.onChoose = { [weak self] url in
            guard let self else { return }
            if let tab = self.documentStore.sessions(in: self.windowID).first(where: { $0.url == url && !$0.isBlank }) {
                _ = self.chooseTabForSplit(tab.id)
            } else {
                do { _ = try self.splitActivePane(documentAt: url, layout: layout) }
                catch { self.view.window?.presentError(error) }
            }
        }
        splitPicker = picker
        syncFromStore(forceSearchRefresh: false)
        picker.focus()
    }

    func chooseTabForSplit(_ id: UUID) -> Bool {
        guard let session = documentStore.session(for: id), !session.isBlank else { return false }
        guard let picker = splitPicker else {
            guard documentStore.isSplitEnabled(in: windowID) else { return false }
            activeReaderViewController().flushPendingReadingPosition()
            documentStore.activateTab(sessionID: id, in: windowID)
            focusActiveReader()
            return true
        }
        let sourceTab = documentStore.publicSessionID(forDisplayedSessionID: picker.sourceID, in: windowID)
        return splitActivePane(layout: picker.direction, sessionID: id == sourceTab ? nil : id)
    }

    @discardableResult
    func cancelSplitPicker() -> Bool {
        guard splitPicker != nil else { return false }
        splitPicker = nil
        syncFromStore(forceSearchRefresh: false)
        focusActiveReader()
        return true
    }

    @discardableResult
    func splitActivePane(
        layout: ReaderSplitLayout, sessionID: UUID? = nil, readingPosition: ReadingPosition? = nil
    ) -> Bool {
        splitPane(from: documentStore.focusedPane(in: windowID), layout: layout,
                  sessionID: sessionID, readingPosition: readingPosition)
    }

    @discardableResult
    func splitPane(
        from pane: ReaderPane, layout: ReaderSplitLayout,
        placement: ReaderSplitPlacement = .after,
        sessionID: UUID? = nil, readingPosition: ReadingPosition? = nil
    ) -> Bool {
        guard canSplitPane(pane, layout: layout), let reader = readers[pane] else {
            NSSound.beep()
            return false
        }
        flushPendingReadingPositions()
        let position = readingPosition ?? (sessionID == nil || isSameDocument(reader.displayedSessionID, sessionID!) ? reader.currentPosition : nil)
        guard documentStore.splitPane(from: pane, layout: layout, placement: placement, sessionID: sessionID,
                                      readingPosition: position, in: windowID) != nil else { return false }
        focusActiveReader()
        return true
    }

    func evaluateTabDrop(
        _ payload: TabDragPayload,
        at point: NSPoint,
        in bounds: NSRect,
        pane: ReaderPane
    ) -> ReaderPaneDropZone? {
        guard !isPresentationEnabled, !isOverviewPresentationActive, splitPicker == nil,
              let sourceTabID = documentStore.publicSessionID(
                  forDisplayedSessionID: payload.sessionID,
                  in: payload.sourceWindowID
              ),
              let draggedSession = documentStore.session(for: sourceTabID),
              !draggedSession.isBlank else { return nil }
        let displayedID = readers[pane]?.displayedSessionID
        let displayedSession = displayedID.flatMap { documentStore.session(for: $0) }
        let paneHasDocument = displayedSession != nil && displayedSession?.isBlank == false
        let canSplitSideBySide = paneHasDocument && canSplitPane(pane, layout: .sideBySide)
        let canSplitStacked = paneHasDocument && canSplitPane(pane, layout: .stacked)
        let sameDocumentInPane = payload.sourceWindowID == windowID && isSameDocument(displayedID, sourceTabID)
        return ReaderPaneGeometry.dropZone(
            at: point,
            in: bounds,
            canSplitSideBySide: canSplitSideBySide,
            canSplitStacked: canSplitStacked,
            allowsCenter: !sameDocumentInPane
        )
    }

    @discardableResult
    func performTabDrop(
        _ payload: TabDragPayload,
        onto pane: ReaderPane,
        zone: ReaderPaneDropZone
    ) -> Bool {
        guard !isPresentationEnabled, !isOverviewPresentationActive, splitPicker == nil else { return false }
        if let layout = zone.splitLayout, !canSplitPane(pane, layout: layout) {
            return false
        }
        flushPendingReadingPositions()
        let reader = readers[pane]
        let position: ReadingPosition? = if zone != .center,
            payload.sourceWindowID == windowID,
            let sourceTabID = documentStore.publicSessionID(
                forDisplayedSessionID: payload.sessionID,
                in: payload.sourceWindowID
            ),
            isSameDocument(reader?.displayedSessionID, sourceTabID) {
            reader?.currentPosition
        } else {
            nil
        }
        guard documentStore.dropSession(
            payload.sessionID,
            from: payload.sourceWindowID,
            onto: pane,
            zone: zone,
            readingPosition: position,
            in: windowID
        ) else { return false }
        focusActiveReader()
        view.window?.makeKeyAndOrderFront(nil)
        return true
    }

    func evaluatePaneDrop(
        _ payload: PaneDragPayload,
        at point: NSPoint,
        in bounds: NSRect,
        targetPane: ReaderPane
    ) -> ReaderPaneDropZone? {
        guard payload.windowID == windowID,
              payload.pane != targetPane,
              !isPresentationEnabled, !isOverviewPresentationActive,
              splitPicker == nil, appliedZoomedPane == nil,
              let layout = documentStore.readerLayout(in: windowID),
              layout.paneIDs.count > 1 else { return nil }

        let canMove: (ReaderSplitLayout, ReaderSplitPlacement) -> Bool = { splitLayout, placement in
            guard let proposed = layout.moving(payload.pane, to: targetPane, layout: splitLayout, placement: placement),
                  !proposed.hasSameStructure(as: layout) else { return false }
            let minimum = ReaderPaneGeometry.minimumSize(for: proposed, divider: self.paneStyle.readerDividerThickness)
            return self.contentContainer.bounds.width >= minimum.width
                && self.contentContainer.bounds.height >= minimum.height
        }

        let canLeft = canMove(.sideBySide, .before)
        let canRight = canMove(.sideBySide, .after)
        let canTop = canMove(.stacked, .before)
        let canBottom = canMove(.stacked, .after)
        guard let zone = ReaderPaneGeometry.dropZone(
            at: point,
            in: bounds,
            canSplitSideBySide: canLeft || canRight,
            canSplitStacked: canTop || canBottom,
            allowsCenter: true
        ) else { return nil }

        switch zone {
        case .left: return canLeft ? .left : .center
        case .right: return canRight ? .right : .center
        case .top: return canTop ? .top : .center
        case .bottom: return canBottom ? .bottom : .center
        case .center: return .center
        }
    }

    @discardableResult
    func performPaneDrop(
        _ payload: PaneDragPayload,
        onto targetPane: ReaderPane,
        zone: ReaderPaneDropZone
    ) -> Bool {
        guard payload.windowID == windowID, payload.pane != targetPane,
              !isPresentationEnabled, !isOverviewPresentationActive,
              splitPicker == nil, appliedZoomedPane == nil else { return false }
        if let splitLayout = zone.splitLayout, let placement = zone.splitPlacement,
           let layout = documentStore.readerLayout(in: windowID) {
            guard let proposed = layout.moving(payload.pane, to: targetPane, layout: splitLayout, placement: placement),
                  !proposed.hasSameStructure(as: layout) else { return false }
            let minimum = ReaderPaneGeometry.minimumSize(for: proposed, divider: paneStyle.readerDividerThickness)
            guard contentContainer.bounds.width >= minimum.width,
                  contentContainer.bounds.height >= minimum.height else { return false }
        }
        flushPendingReadingPositions()
        guard documentStore.movePane(payload.pane, onto: targetPane, zone: zone, in: windowID) else { return false }
        focusActiveReader()
        return true
    }

    var testingSplitView: NSSplitView? { renderedRoot as? NSSplitView }
    var testingActiveSplitMinimumConstraintCount: Int { splitHosts.count * 2 }
    private func paneFrames(for layout: ReaderLayoutNode) -> [ReaderPane: NSRect] {
        ReaderPaneGeometry.frames(for: layout, in: contentContainer.bounds, divider: paneStyle.readerDividerThickness)
    }

    var testingPaneFrames: [ReaderPane: NSRect] {
        guard let tree = appliedLayout else { return [:] }
        return paneFrames(for: tree)
    }
    func fitToWidth() {
        activeReaderViewController().fitToWidth()
    }

    func fitToTextWidth() {
        activeReaderViewController().fitToTextWidth()
    }

    /// After left/right chrome collapse or width pin, force readers to match the
    /// new center size (fit-width / fit-height reflow + recenter).
    func prepareReadersForChromeLayoutChange(animated: Bool = false) {
        allReaderViewControllers.forEach { $0.prepareForChromeSizeChange(animated: animated) }
    }

    func prepareChromePreviews(forWidth width: CGFloat) {
        guard let layout = appliedLayout, width < view.bounds.width else { return }
        var bounds = contentContainer.bounds
        bounds.size.width -= view.bounds.width - width
        let frames = ReaderPaneGeometry.frames(for: layout, in: bounds, divider: paneStyle.readerDividerThickness)
        for (pane, frame) in frames {
            let targetWidth = pane == appliedZoomedPane ? bounds.width : frame.width
            readers[pane]?.prepareChromePreview(forPaneWidth: targetWidth)
        }
    }

    func reflowReadersForChromeLayoutChange() {
        allReaderViewControllers.forEach { $0.reflowForContainerSizeChange(completesChromeAnimation: true) }
    }

    /// Keeps each reader's viewport center fixed across a synchronous height change.
    func reflowReadersPreservingViewport(during change: () -> Void) {
        let anchors = allReaderViewControllers.map { ($0, $0.captureChromeAnchor()) }
        change()
        anchors.forEach { $0.reflowForContainerSizeChange(completesChromeAnimation: true, anchor: $1) }
    }

    func fitToHeight() {
        activeReaderViewController().fitToHeight()
    }

    func fitToPage() {
        activeReaderViewController().fitToPage()
    }

    func zoomIn() {
        activeReaderViewController().zoomIn()
    }

    func zoomOut() {
        activeReaderViewController().zoomOut()
    }

    func goToNextPage() {
        _ = turnActivePage(direction: 1)
    }

    func goToPreviousPage() {
        _ = turnActivePage(direction: -1)
    }

    func scrollHalfPageDown() {
        let reader = activeReaderViewController()
        guard reader.scrollHalfPageDown() == false else { return }
        if reader.usesContinuousScrolling == false {
            guard reader.goToNextPage() == false else { return }
        }
        goToContinuousReadingBoundary(direction: 1)
    }

    func scrollHalfPageUp() {
        let reader = activeReaderViewController()
        guard reader.scrollHalfPageUp() == false else { return }
        if reader.usesContinuousScrolling == false {
            guard reader.goToPreviousPageBottom() == false else { return }
        }
        goToContinuousReadingBoundary(direction: -1)
    }

    func goToFirstPage() {
        activeReaderViewController().goToFirstPage()
    }

    func goToLastPage() {
        activeReaderViewController().goToLastPage()
    }

    func navigateBack() {
        activeReaderViewController().navigateBack()
    }

    func navigateForward() {
        activeReaderViewController().navigateForward()
    }

    @discardableResult
    func goToPage(_ pageIndex: Int) -> Bool {
        activeReaderViewController().goToPage(pageIndex)
    }

    /// Shared exact destination route for right/floating Outline and future
    /// cross-document navigation sources.
    @discardableResult
    func navigate(to request: OutlineNavigationRequest) -> Bool {
        navigate(to: request.position, in: request.sessionID)
    }

    @discardableResult
    func navigate(to position: ReadingPosition, in sessionID: UUID) -> Bool {
        guard documentStore.session(for: sessionID) != nil else { return false }
        let reader = activeReaderViewController()
        let sameDocument = isSameDocument(reader.displayedSessionID, sessionID)
        if sameDocument == false {
            reader.recordCurrentPositionForNavigation()
            let focusedPane = documentStore.focusedPane(in: windowID)
            let targetPane = documentStore.isSplitEnabled(in: windowID) ? focusedPane : nil
            documentStore.activate(sessionID: sessionID, in: windowID, targetPane: targetPane)
        }
        let destinationReader = activeReaderViewController()
        guard isSameDocument(destinationReader.displayedSessionID, sessionID) else { return false }
        return destinationReader.go(to: position, recordHistory: sameDocument)
    }

    @discardableResult
    private func turnPageAcrossBoundary(direction: Int, in pane: ReaderPane) -> Bool {
        documentStore.setFocusedPane(pane, in: windowID)
        return goToContinuousReadingBoundary(direction: direction, usesBookPageTurn: activeReaderViewController().usesBookLayout)
    }

    @discardableResult
    private func turnActivePage(direction: Int) -> Bool {
        let reader = activeReaderViewController()
        let didTurn = direction > 0 ? reader.goToNextPage() : reader.goToPreviousPage()
        return didTurn || goToContinuousReadingBoundary(
            direction: direction,
            usesBookPageTurn: reader.usesBookLayout
        )
    }

    @discardableResult
    private func goToContinuousReadingBoundary(
        direction: Int,
        usesBookPageTurn: Bool = false
    ) -> Bool {
        let focusedPane = documentStore.focusedPane(in: windowID)
        guard let displayedSessionID = documentStore.displayedSessionID(for: focusedPane, in: windowID),
              let sourceSessionID = documentStore.publicSessionID(
                forDisplayedSessionID: displayedSessionID,
                in: windowID
              ),
              var target = documentStore.continuousReadingTarget(
                from: sourceSessionID,
                direction: direction,
                in: windowID
              ) else {
            return false
        }

        if usesBookPageTurn, direction < 0,
           documentStore.session(for: target.sessionID)?.displayMode.usesBookLayout == true,
           let document = try? documentStore.pdfDocument(for: target.sessionID),
           document.pageCount > 0,
           let page = document.page(at: document.pageCount - 1) {
            let lastPageIndex = document.pageCount - 1
            let bounds = page.bounds(for: .cropBox)
            target.readingPosition = ReadingPosition(
                pageIndex: lastPageIndex,
                point: NSPoint(x: bounds.maxX, y: bounds.maxY)
            )
        }
        let targetPane = documentStore.isSplitEnabled(in: windowID) ? focusedPane : nil
        return documentStore.activateContinuousReadingTarget(
            target,
            in: windowID,
            targetPane: targetPane
        ) != nil
    }

    private func activateHistorySession(_ sessionID: UUID, in pane: ReaderPane) -> UUID? {
        guard let requestedSession = documentStore.session(for: sessionID),
              let workspace = documentStore.windowWorkspace(for: windowID),
              workspace.sessionIDs.contains(sessionID)
                || documentStore.readerPanes(in: windowID).contains(where: { $0.sessionID == sessionID }) else { return nil }
        let targetPane = documentStore.isSplitEnabled(in: windowID) ? pane : nil
        documentStore.activate(sessionID: sessionID, in: windowID, targetPane: targetPane)
        let resolvedPane = documentStore.focusedPane(in: windowID)
        guard let resolvedSessionID = documentStore.displayedSessionID(for: resolvedPane, in: windowID),
              documentStore.session(for: resolvedSessionID)?.url == requestedSession.url else { return nil }
        return resolvedSessionID
    }

    @discardableResult
    func triggerAnnotationShortcut(_ type: AnnotationMarkupType) -> Bool {
        activeReaderViewController().triggerAnnotationShortcut(type)
    }

    @discardableResult
    func addOrEditComment() -> Bool {
        activeReaderViewController().addOrEditComment()
    }

    func exitHighlightMode() {
        activeReaderViewController().exitHighlightMode()
    }

    func setHighlightColor(_ color: HighlightColor) {
        activeReaderViewController().setHighlightColor(color)
    }

    @discardableResult
    func removeHighlightUnderCursor() -> Bool {
        activeReaderViewController().removeHighlightUnderCursor()
    }

    @discardableResult
    func undoLastHighlight() -> Bool {
        activeReaderViewController().undoLastHighlight()
    }

    @discardableResult
    func redoLastHighlight() -> Bool {
        activeReaderViewController().redoLastHighlight()
    }

    @discardableResult
    func toggleReadingFocusMode() -> Bool {
        isReadingFocusModeEnabled.toggle()
        allReaderViewControllers.forEach { $0.setReadingFocusModeEnabled(isReadingFocusModeEnabled) }
        return isReadingFocusModeEnabled
    }

    var isHorizontalPanLocked: Bool {
        activeReaderViewController().isHorizontalPanLocked
    }

    @discardableResult
    func toggleHorizontalPanLock() -> Bool {
        activeReaderViewController().toggleHorizontalPanLock()
    }

    func setReadingFocusSettings(_ settings: ReadingFocusSettings) {
        readingFocusSettingsOverride = settings
        applyReadingFocusSettings()
    }

    func resetReadingFocusSettings() {
        readingFocusSettingsOverride = nil
        applyReadingFocusSettings()
    }

    func showReadingFocusControls() {
        guard documentStore.activeSession(in: windowID)?.isBlank == false else { return }
        if readingFocusControlsPopover?.isShown == true {
            readingFocusControlsPopover?.close()
            return
        }

        if isReadingFocusModeEnabled == false {
            _ = toggleReadingFocusMode()
        }

        let controls = ReadingFocusControlsViewController(
            settings: readingFocusSettings,
            defaultSettings: documentStore.appConfiguration.reader.readingFocus
        )
        controls.onSettingsChanged = { [weak self] settings in
            self?.setReadingFocusSettings(settings)
        }
        controls.onResetToDefaults = { [weak self, weak controls] in
            guard let self else { return }
            self.resetReadingFocusSettings()
            controls?.apply(
                settings: self.readingFocusSettings,
                defaultSettings: self.documentStore.appConfiguration.reader.readingFocus
            )
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = controls
        readingFocusControlsPopover = popover

        let reader = activeReaderViewController()
        let readerView = reader.view
        let pointInView: NSPoint
        if let window = readerView.window {
            pointInView = readerView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        } else {
            pointInView = NSPoint(x: readerView.bounds.midX, y: readerView.bounds.midY)
        }
        let anchorPoint = NSPoint(
            x: min(max(pointInView.x, readerView.bounds.minX + 8), readerView.bounds.maxX - 8),
            y: min(max(pointInView.y, readerView.bounds.minY + 8), readerView.bounds.maxY - 8)
        )
        readingFocusControlsReader = reader
        reader.setReadingFocusControlsPresented(true, anchorPointInView: anchorPoint)
        popover.show(
            relativeTo: NSRect(origin: anchorPoint, size: NSSize(width: 1, height: 1)),
            of: readerView,
            preferredEdge: .maxY
        )
    }

    func popoverDidClose(_ notification: Notification) {
        readingFocusControlsReader?.setReadingFocusControlsPresented(false)
        readingFocusControlsReader = nil
        readingFocusControlsPopover = nil
    }

    func refreshLanguage() {
        title = L10n.text("Reader", "阅读器")
        allReaderViewControllers.forEach { $0.refreshLanguage() }
        splitPicker?.refreshChromeColors()
        floatingOutlineViewController.refreshLanguage()
    }

    func refreshThemeAppearance() {
        allReaderViewControllers.forEach { $0.refreshThemeAppearance() }
        splitPicker?.refreshChromeColors()
        floatingOutlineViewController.refreshChromeColors()
        hosts.values.forEach { $0.refreshAppearance() }
        splitHosts.values.forEach { $0.needsDisplay = true }
    }

    func saveAnnotations() throws {
        try activeReaderViewController().saveAnnotations()
    }

    func flushPendingReadingPositions() {
        allReaderViewControllers.forEach { $0.flushPendingReadingPosition() }
    }

    func focus(on highlight: DocumentHighlightGroup) {
        activeReaderViewController().focus(on: highlight)
    }

    func showFindBar(scope: SearchScope? = nil) {
        activeReaderViewController().showFindBar(scope: scope)
    }

    func hideFindBar() {
        activeReaderViewController().hideFindBar()
    }


    func showQuickOutline() {
        _ = floatingOutlineViewController.toggleQuickNavigation()
    }

    @discardableResult
    func splitActivePane(documentAt url: URL, layout: ReaderSplitLayout) throws -> Bool {
        let pane = documentStore.focusedPane(in: windowID)
        guard canSplitPane(pane, layout: layout) else {
            NSSound.beep()
            return false
        }
        flushPendingReadingPositions()
        guard try documentStore.splitPane(from: pane, layout: layout, documentAt: url, in: windowID) != nil else { return false }
        focusActiveReader()
        return true
    }

    @objc private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID), !notification.isOnlySidebarChromeChange,
              !notification.isOnlyReadingPositionChange else { return }
        let change = notification.documentStoreChange
        guard !change.intersection([.content, .tabs, .search, .appearance]).isEmpty else { return }
        syncFromStore(forceSearchRefresh: change.containsOnly(.search))
    }

    private func syncFromStore(forceSearchRefresh: Bool = true) {
        guard !isSynchronizingFromStore else { return }
        isSynchronizingFromStore = true
        defer { isSynchronizingFromStore = false }
        var layout = documentStore.readerLayout(in: windowID) ?? .pane(.primary)
        let groupID = documentStore.windowWorkspace(for: windowID)?.activeGroup?.id
        let paneIDs = layout.paneIDs
        // Preview only in the view tree. The stored layout and reading sessions
        // remain intact until the user chooses a document.
        if splitPicker?.sourceID != documentStore.activeSessionID(in: windowID) { splitPicker = nil }
        if let picker = splitPicker {
            let pane = documentStore.focusedPane(in: windowID)
            layout = layout.replacing(pane, with: .split(id: picker.branchID, layout: picker.direction,
                ratio: 0.5, first: .pane(pane), second: .pane(picker.pane)))
        }
        let zoomedPane = splitPicker == nil ? documentStore.zoomedPane(in: windowID) : nil
        let oldIDs = Set(orderedPaneIDs)
        let addedIDs = Set(paneIDs).subtracting(oldIDs)
        let layoutChanged = appliedLayout != layout || appliedZoomedPane != zoomedPane
        let paneCollectionChanged = orderedPaneIDs != paneIDs
        var anchors: [ReaderPane: ReadingPosition] = [:]
        var resizedIDs: Set<ReaderPane> = []
        if layoutChanged {
            let desiredFrames = paneFrames(for: layout)
            for pane in paneIDs {
                guard let reader = readers[pane], let host = hosts[pane] else { continue }
                let desiredSize = pane == zoomedPane ? contentContainer.bounds.size : desiredFrames[pane]?.size ?? .zero
                if abs(host.bounds.width - desiredSize.width) > 0.5 || abs(host.bounds.height - desiredSize.height) > 0.5 {
                    resizedIDs.insert(pane)
                    anchors[pane] = reader.currentPosition
                    reader.prepareForChromeSizeChange()
                }
            }
        }
        for pane in oldIDs.subtracting(paneIDs) {
            overviewPaneIDs.remove(pane)
            guard let reader = readers.removeValue(forKey: pane) else { continue }
            reader.flushPendingReadingPosition()
            reader.setLocalEventMonitoringEnabled(false)
            reader.targetSessionID = nil
            hosts.removeValue(forKey: pane)?.removeFromSuperview()
            reader.removeFromParent()
        }
        for pane in paneIDs where readers[pane] == nil { createReader(for: pane) }
        orderedPaneIDs = paneIDs
        var changedSessionIDs: Set<ReaderPane> = []
        var filledEmptyPaneIDs: Set<ReaderPane> = []
        var pendingSessionIDs: [ReaderPane: UUID] = [:]
        for pane in paneIDs {
            let sessionID = documentStore.displayedSessionID(for: pane, in: windowID)
            if readers[pane]?.targetSessionID != sessionID {
                if appliedGroupID == groupID, paneIDs.count > 1, oldIDs.contains(pane), readers[pane]?.targetSessionID == nil {
                    filledEmptyPaneIDs.insert(pane)
                }
                pendingSessionIDs[pane] = sessionID
                changedSessionIDs.insert(pane)
                anchors[pane] = sessionID.flatMap { documentStore.session(for: $0)?.lastReadPosition }
            }
        }
        applyReadingFocusSettings()
        if layoutChanged || paneCollectionChanged {
            // Detach old documents before resizing their hosts. Ordinary tab
            // switches retain the previous binding so the reader can announce
            // the new file name.
            for pane in changedSessionIDs where readers[pane]?.targetSessionID != nil {
                readers[pane]?.targetSessionID = nil
            }
        }
        let isNewSplit = appliedGroupID == groupID && appliedLayout != nil && !addedIDs.isEmpty && oldIDs.isSubset(of: Set(paneIDs))
        let isPureZoomTransition = layoutChanged
            && !paneCollectionChanged
            && changedSessionIDs.isEmpty
            && appliedLayout == layout
            && appliedZoomedPane != zoomedPane
            && Self.paneZoomAnimationDuration > 0
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && view.window?.isVisible == true

        if layoutChanged || paneCollectionChanged {
            zoomAnimationGeneration += 1
            let generation = zoomAnimationGeneration
            let desiredFrames = paneFrames(for: layout)

            if isPureZoomTransition, let targetPane = zoomedPane, let host = hosts[targetPane] {
                let startFrame = desiredFrames[targetPane] ?? zoomContainer.bounds
                NSLayoutConstraint.deactivate(zoomConstraints)
                zoomConstraints = []
                zoomContainer.subviews.forEach { $0.removeFromSuperview() }
                host.removeFromSuperview()
                host.translatesAutoresizingMaskIntoConstraints = true
                host.autoresizingMask = []
                zoomContainer.addSubview(host)
                host.frame = startFrame
                zoomContainer.isHidden = false
                contentContainer.isHidden = false
                contentContainer.alphaValue = 1
                appliedLayout = layout
                appliedZoomedPane = zoomedPane
                let capturedAnchors = anchors
                let capturedResized = resizedIDs
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = Self.paneZoomAnimationDuration
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                    host.animator().frame = zoomContainer.bounds
                    contentContainer.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.zoomAnimationGeneration == generation else { return }
                        self.contentContainer.isHidden = true
                        self.contentContainer.alphaValue = 1
                        self.zoomConstraints = self.edgeConstraints(for: host, in: self.zoomContainer)
                        NSLayoutConstraint.activate(self.zoomConstraints)
                        self.view.layoutSubtreeIfNeeded()
                        self.applyFloatingOutlineSize()
                        for pane in capturedResized {
                            guard let reader = self.readers[pane] else { continue }
                            reader.reflowForContainerSizeChange()
                            if let anchor = capturedAnchors[pane] { _ = reader.go(to: anchor, recordHistory: false) }
                        }
                    }
                })
            } else if isPureZoomTransition, let previousPane = appliedZoomedPane, let host = hosts[previousPane] {
                let targetFrame = desiredFrames[previousPane] ?? zoomContainer.bounds
                NSLayoutConstraint.deactivate(zoomConstraints)
                zoomConstraints = []
                host.translatesAutoresizingMaskIntoConstraints = true
                host.autoresizingMask = []
                host.frame = zoomContainer.bounds
                zoomContainer.isHidden = false
                contentContainer.isHidden = false
                contentContainer.alphaValue = 0
                appliedLayout = layout
                appliedZoomedPane = nil
                let capturedAnchors = anchors
                let capturedResized = resizedIDs
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = Self.paneZoomAnimationDuration
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                    host.animator().frame = targetFrame
                    contentContainer.animator().alphaValue = 1
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.zoomAnimationGeneration == generation else { return }
                        self.mountLayoutSynchronously(layout, zoomedPane: nil)
                        for pane in capturedResized {
                            guard let reader = self.readers[pane] else { continue }
                            reader.reflowForContainerSizeChange()
                            if let anchor = capturedAnchors[pane] { _ = reader.go(to: anchor, recordHistory: false) }
                        }
                    }
                })
            } else {
                mountLayoutSynchronously(layout, zoomedPane: zoomedPane)
            }
        }
        // PDFKit restores its viewport while binding a document. New readers
        // must already occupy their final pane bounds before that restoration.
        for pane in changedSessionIDs {
            readers[pane]?.targetSessionID = pendingSessionIDs[pane]
        }
        if (layoutChanged && !isPureZoomTransition) || paneCollectionChanged {
            for pane in resizedIDs.union(addedIDs) {
                guard let reader = readers[pane] else { continue }
                reader.reflowForContainerSizeChange()
                if isNewSplit { reader.fitToWidth() }
                if let anchor = anchors[pane] ?? reader.targetSessionID.flatMap({ documentStore.session(for: $0)?.lastReadPosition }) {
                    _ = reader.go(to: anchor, recordHistory: false)
                }
            }
        }
        for pane in filledEmptyPaneIDs {
            guard let reader = readers[pane] else { continue }
            reader.reflowForContainerSizeChange()
            reader.fitToWidth()
            if let anchor = anchors[pane] { _ = reader.go(to: anchor, recordHistory: false) }
        }
        appliedGroupID = groupID
        let focusedPane = documentStore.focusedPane(in: windowID)
        for (index, pane) in paneIDs.enumerated() {
            let isSplit = paneIDs.count > 1
            let isZoomed = zoomedPane == pane && isSplit
            readers[pane]?.setPaneNumber(
                isSplit ? index + 1 : nil,
                totalPanes: paneIDs.count,
                focused: pane == focusedPane,
                isZoomed: isZoomed,
                dragPayload: isSplit && zoomedPane == nil ? PaneDragPayload(windowID: windowID, pane: pane) : nil
            )
            readers[pane]?.setLocalEventMonitoringEnabled(zoomedPane == nil || zoomedPane == pane)
        }
        documentStore.rebuildSearchIfNeeded(in: windowID)
        let searchSource = documentStore.searchSnapshot(in: windowID).source
        if forceSearchRefresh || appliedSearchSource != searchSource || !changedSessionIDs.isEmpty {
            appliedSearchSource = searchSource
            for reader in allReaderViewControllers { syncSearchHighlights(for: reader, sessionID: reader.targetSessionID) }
        }
        if paneCollectionChanged { readersDidChange?() }
        if appliedFocusedPane != focusedPane || layoutChanged || !changedSessionIDs.isEmpty {
            appliedFocusedPane = focusedPane
            updateFocusMark()
            recentFocus.removeAll { $0 == focusedPane || !paneIDs.contains($0) }
            recentFocus.insert(focusedPane, at: 0)
            floatingOutlineViewController.bind(to: activeReaderViewController().pdfView)
            onFocusedReaderDidChange?(activeReaderViewController().pdfView)
            activeReaderViewController().publishViewportPosition(force: true)
        }
        updateFloatingOutlineSuppression()
    }

    private func mountLayoutSynchronously(_ layout: ReaderLayoutNode, zoomedPane: ReaderPane?) {
        NSLayoutConstraint.deactivate(zoomConstraints)
        zoomConstraints = []
        NSLayoutConstraint.deactivate(rootConstraints)
        rootConstraints = []
        zoomContainer.subviews.forEach { $0.removeFromSuperview() }
        let root = render(layout)
        updateSplitGeometry(for: layout)
        if renderedRoot !== root {
            if renderedRoot?.superview === contentContainer { renderedRoot?.removeFromSuperview() }
            contentContainer.addSubview(root)
            renderedRoot = root
        }
        rootConstraints = edgeConstraints(for: root, in: contentContainer)
        NSLayoutConstraint.activate(rootConstraints)
        root.frame = contentContainer.bounds
        root.layoutSubtreeIfNeeded()
        let liveSplitIDs = splitIDs(in: layout)
        for id in Set(splitHosts.keys).subtracting(liveSplitIDs) {
            splitHosts.removeValue(forKey: id)?.removeFromSuperview()
        }
        contentContainer.alphaValue = 1
        contentContainer.isHidden = zoomedPane != nil
        zoomContainer.isHidden = zoomedPane == nil
        if let pane = zoomedPane, let host = hosts[pane] {
            host.removeFromSuperview()
            zoomContainer.addSubview(host)
            host.frame = zoomContainer.bounds
            zoomConstraints = edgeConstraints(for: host, in: zoomContainer)
            NSLayoutConstraint.activate(zoomConstraints)
        }
        appliedLayout = layout
        appliedZoomedPane = zoomedPane
        view.layoutSubtreeIfNeeded()
        applyFloatingOutlineSize()
    }

    private func updateFocusMark() {
        let showFocus = hosts.count > 1 && appliedZoomedPane == nil && !isPresentationEnabled
        for (pane, host) in hosts {
            host.focusMark.isHidden = !showFocus || pane != appliedFocusedPane
        }
    }

    private func createReader(for pane: ReaderPane) {
        let reader = ReaderViewController(documentStore: documentStore, windowID: windowID)
        let host = ReaderPaneHostView(frame: .zero)
        host.identifier = .init("readingPanel")
        host.apply(paneStyle)
        readers[pane] = reader
        hosts[pane] = host
        addChild(reader)
        reader.onFocusRequested = { [weak self] in
            guard let self else { return }
            self.cancelSplitPicker()
            self.documentStore.setFocusedPane(pane, in: self.windowID)
        }
        reader.onPageBoundaryRequested = { [weak self] direction in
            self?.turnPageAcrossBoundary(direction: direction, in: pane) ?? false
        }
        reader.onHistorySessionNavigationRequested = { [weak self] id in self?.activateHistorySession(id, in: pane) }
        reader.onOverviewPresentationDidChange = { [weak self] active in
            guard let self else { return }
            if active { self.overviewPaneIDs.insert(pane) }
            else { self.overviewPaneIDs.remove(pane) }
            self.updateFloatingOutlineSuppression()
            self.onOverviewPresentationDidChange?()
        }
        reader.onSplitRequested = { [weak self] sessionID, position, layout in
            self?.splitPane(from: pane, layout: layout, sessionID: sessionID, readingPosition: position) ?? false
        }
        reader.onRestoreSplitZoomRequested = { [weak self] in
            self?.togglePaneZoom(for: pane)
        }
        reader.onEqualizeSplitRequested = { [weak self] in
            self?.equalizeSplitRatios()
        }
        reader.onClosePaneRequested = { [weak self] in
            _ = self?.closePane(pane)
        }
        reader.onExitSplitRequested = { [weak self] in
            self?.exitSplit()
        }
        host.onEvaluateTabDrop = { [weak self] payload, point, bounds in
            self?.evaluateTabDrop(payload, at: point, in: bounds, pane: pane)
        }
        host.onPerformTabDrop = { [weak self] payload, zone in
            self?.performTabDrop(payload, onto: pane, zone: zone) ?? false
        }
        host.onEvaluatePaneDrop = { [weak self] payload, point, bounds in
            self?.evaluatePaneDrop(payload, at: point, in: bounds, targetPane: pane)
        }
        host.onPerformPaneDrop = { [weak self] payload, zone in
            self?.performPaneDrop(payload, onto: pane, zone: zone) ?? false
        }
        embed(reader, in: host)
        host.installOverlays()
        reader.setReadingFocusModeEnabled(isReadingFocusModeEnabled)
        reader.setReadingFocusSettings(readingFocusSettings)
        reader.setPresentationEnabled(isPresentationEnabled)
    }

    private func render(_ node: ReaderLayoutNode) -> NSView {
        switch node {
        case let .pane(pane):
            if let picker = splitPicker, picker.pane == pane { return picker }
            return hosts[pane]!
        case let .split(id, layout, ratio, first, second):
            let host: ReaderSplitHostView
            if let existing = splitHosts[id] { host = existing }
            else {
                host = ReaderSplitHostView(id: id, layout: layout, ratio: ratio)
                splitHosts[id] = host
                host.onWillResize = { [weak self] panes in self?.prepareForDividerResize(panes) }
                host.onDidResize = { [weak self] panes in self?.completeDividerResize(panes) }
                host.onRatioChanged = { [weak self] id, ratio in
                    guard let self else { return }
                    self.documentStore.updateSplitRatio(ratio, splitID: id, in: self.windowID)
                }
            }
            host.isVertical = layout == .sideBySide
            host.ratio = ratio
            host.paneIDs = node.paneIDs
            host.install(first: render(first), second: render(second))
            return host
        }
    }

    private func updateSplitGeometry(for node: ReaderLayoutNode) {
        guard case let .split(id, _, _, first, second) = node, let host = splitHosts[id] else { return }
        updateSplitGeometry(for: first)
        updateSplitGeometry(for: second)
        host.paneStyle = paneStyle
        host.firstMinimumSize = ReaderPaneGeometry.minimumSize(for: first, divider: host.dividerThickness)
        host.secondMinimumSize = ReaderPaneGeometry.minimumSize(for: second, divider: host.dividerThickness)
        host.resizeSubviews(withOldSize: host.bounds.size)
        host.needsDisplay = true
    }

    private func splitIDs(in node: ReaderLayoutNode) -> Set<UUID> {
        switch node {
        case .pane: return []
        case let .split(id, _, _, first, second): return Set([id]).union(splitIDs(in: first)).union(splitIDs(in: second))
        }
    }

    private func prepareForDividerResize(_ panes: [ReaderPane]) {
        dividerReadingPositions = [:]
        for pane in panes {
            dividerReadingPositions[pane] = readers[pane]?.currentPosition
            readers[pane]?.prepareForChromeSizeChange()
        }
    }

    private func completeDividerResize(_ panes: [ReaderPane]) {
        for pane in panes {
            readers[pane]?.reflowForContainerSizeChange()
            if let anchor = dividerReadingPositions[pane] { _ = readers[pane]?.go(to: anchor, recordHistory: false) }
        }
        dividerReadingPositions = [:]
        applyFloatingOutlineSize()
    }

    private func isSameDocument(_ displayedID: UUID?, _ requestedID: UUID) -> Bool {
        guard let displayedID else { return false }
        if displayedID == requestedID { return true }
        let current = documentStore.publicSessionID(forDisplayedSessionID: displayedID, in: windowID)
        let requested = documentStore.publicSessionID(forDisplayedSessionID: requestedID, in: windowID)
        return current != nil && current == requested
    }

    private func updateFloatingOutlineSuppression() {
        floatingOutlineViewController.setSuppressed(splitPicker != nil || isPresentationEnabled || !overviewPaneIDs.isEmpty)
    }

    private func applyReadingFocusSettings() {
        let settings = readingFocusSettings
        guard appliedReadingFocusSettings != settings else { return }
        appliedReadingFocusSettings = settings
        allReaderViewControllers.forEach { $0.setReadingFocusSettings(settings) }
    }

    private func syncSearchHighlights(for reader: ReaderViewController, sessionID: UUID?) {
        guard let sessionID, !documentStore.searchSnapshot(in: windowID).query.isEmpty else {
            reader.clearSearchResults()
            return
        }
        reader.applySearchResults(documentStore.searchSelections(for: sessionID, in: windowID), selectedMatchIndex: nil)
    }

    private func embed(_ controller: NSViewController, in hostView: NSView) {
        let childView = controller.view
        childView.translatesAutoresizingMaskIntoConstraints = false
        hostView.addSubview(childView)
        NSLayoutConstraint.activate([
            childView.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
            childView.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
            childView.topAnchor.constraint(equalTo: hostView.topAnchor),
            childView.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
        ])
    }

    private func edgeConstraints(for child: NSView, in host: NSView) -> [NSLayoutConstraint] {
        child.translatesAutoresizingMaskIntoConstraints = false
        return [
            child.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            child.topAnchor.constraint(equalTo: host.topAnchor),
            child.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ]
    }

    private func applyFloatingOutlineSize() {
        guard isViewLoaded, floatingOutlineWidthConstraint != nil, floatingOutlineHeightConstraint != nil else { return }
        let maximumWidth = max(contentContainer.bounds.width - 28, 28)
        // Leave the floating window controls and the pane status bar clear at either end.
        let verticalInset: CGFloat = 40
        let maximumHeight = max(contentContainer.bounds.height - verticalInset * 2, 0)
        floatingOutlineViewController.setMaximumAvailableHeight(maximumHeight)
        let size = floatingOutlineViewController.preferredSize
        let width = min(size.width, maximumWidth)
        let height = min(size.height, maximumHeight)
        if abs(floatingOutlineWidthConstraint.constant - width) > 0.5 { floatingOutlineWidthConstraint.constant = width }
        if abs(floatingOutlineHeightConstraint.constant - height) > 0.5 { floatingOutlineHeightConstraint.constant = height }

        // Keep the status bar clear of the rail even when a stacked split ends at its midpoint.
        let railSize = floatingOutlineViewController.railSize
        let rail = floatingOutlineViewController.view.isHidden ? .zero : NSRect(
            x: panel.bounds.maxX - outlineTrailingInset - railSize.width,
            y: panel.bounds.midY - railSize.height / 2, width: railSize.width, height: railSize.height)
        for reader in allReaderViewControllers where reader.view.isDescendant(of: panel) {
            reader.positionStatusBar(avoiding: rail, in: panel)
        }
    }
}
