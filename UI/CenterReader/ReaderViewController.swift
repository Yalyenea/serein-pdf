import AppKit
import CoreImage
import PDFKit

extension Notification.Name {
    static let readerViewportDidChange = Notification.Name("SereinReaderViewportDidChange")
}

enum FindNavigationAction: Equatable {
    case selectNext
    case selectPrevious
    case activateSelected
    case activateNext
    case activatePrevious
}

struct SubmittedSearchKey: Equatable {
    let query: String
    let scope: SearchScope
    let options: SearchOptions
}

struct PDFViewportAnchor {
    enum Center { case pdfView, clip }
    let center: Center
    let page: PDFPage
    let pagePoint: NSPoint
}

final class ReaderViewController: NSViewController {
    static let textFitHorizontalPadding: CGFloat = 24
    static let bookFitHorizontalInset: CGFloat = 32
    static let bookFitVerticalInset: CGFloat = 24
    static let bookSpreadGap: CGFloat = 14

    let documentStore: DocumentStore
    let windowID: UUID
    let pdfView = ReaderPDFView()
    private(set) var epubReader: EPUBReader?
    var readingResponder: NSView { epubReader?.textView ?? pdfView }
    var onFocusRequested: (() -> Void)?
    var onFindActionRequested: ((FindNavigationAction) -> Void)?
    var onOpenURLsRequested: (([URL]) -> Void)?
    var onOverviewPresentationDidChange: ((Bool) -> Void)?
    var onHistorySessionNavigationRequested: ((UUID) -> UUID?)?
    var onPageBoundaryRequested: (Int) -> Bool = { _ in false }
    var onSplitRequested: ((UUID, ReadingPosition, ReaderSplitLayout) -> Bool)?
    var onRestoreSplitZoomRequested: (() -> Void)?
    var onEqualizeSplitRequested: (() -> Void)?
    var onClosePaneRequested: (() -> Void)?
    var onExitSplitRequested: (() -> Void)?
    var onSendSelectionToCodexRequested: ((String) -> Void)?
    var onSendPageImageToCodexRequested: ((NSImage, Int) -> Void)?
    /// When true for a groupID, hover preview is suppressed (e.g. same row selected in Annotations sidebar).
    var shouldSuppressAnnotationPreview: ((String) -> Bool)?
    let pdfContainerView = PDFContainerView()
    var presentationOverlay: PresentationAnnotationOverlayView { pdfContainerView.presentationOverlay }
    let emptyStateContainer = NSStackView()
    let blankPage = BlankPageView()
    let emptyStateErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let highlightModeIndicator = ReaderNoticeView()
    private let switchTitleToastView = ReaderNoticeView()
    lazy var annotationInteraction = ReaderAnnotationInteractionController(
        documentStore: documentStore,
        pdfView: pdfView
    )
    let overviewGridView = OverviewGridView()
    var isFocusedReader = true
    var readingTools: PDFToolStrip?
    var pdfEditor: PDFEditorOverlay?
    var toolbarOutlineRail = NSRect.zero
    var overviewOrigin: ReadingPosition?
    var overviewLayoutSize: CGSize = .zero
    lazy var referencePreview = ReaderReferencePreviewController(documentStore: documentStore)
    lazy var translationController = ReaderTranslationController(documentStore: documentStore)
    let findBarView = FindBarView()
    var pdfContainerTopConstraint: NSLayoutConstraint?
    var readerState = ReaderState()
    var displayedSessionID: UUID?
    var displayedReadingPosition: ReadingPosition?
    var lastPublishedViewport: (sessionID: UUID, position: ReadingPosition)?
    var displayedDisplayMode: ReaderDisplayMode?
    var displayedScaleMode: ReaderScaleMode?
    var isApplyingStoreState = false
    var isApplyingProgrammaticScale = false
    var isApplyingHighlightSelection = false
    /// Owned Cmd+[ / ] history. PDFKit's stack is wiped by store re-`go(to:)` and
    /// misses some paths; we record intentional jumps and external page changes.
    var navigationBackStack: [NavigationHistoryEntry] = []
    var navigationForwardStack: [NavigationHistoryEntry] = []
    var historyNavigationEpoch = 0
    var isNavigatingHistory: Bool { historyNavigationEpoch != 0 }
    var pendingExternalNavigation: PendingExternalNavigation?
    var externalNavigationToken = 0
    nonisolated(unsafe) var leftMouseDownMonitor: Any?
    nonisolated(unsafe) var leftMouseUpMonitor: Any?
    nonisolated(unsafe) var panLockScrollMonitor: Any?
    nonisolated(unsafe) var magnificationMonitor: Any?
    var wantsLocalEventMonitoring = true
    var bookPageTurnScrollAccumulator: CGFloat = 0
    var lastBookPageTurnScrollTimestamp: TimeInterval?
    var lastBookPageTurnTimestamp: TimeInterval?
    var bookScrollAxis = BookScrollAxis.undecided
    var bookScrollGestureOwnedByReader = false
    var consumeBookDirectScrollUntilEnd = false
    var consumeBookMomentumUntilEnd = false
    var ownsVerticalPageGesture = false
    var verticalPageTurnAccumulator: CGFloat = 0
    var didTurnPageInVerticalGesture = false
    struct ChromeResizeState {
        let sessionID: UUID
        let width: CGFloat
        let scale: CGFloat
        let anchor: PDFViewportAnchor
    }
    var chromeResizeState: ChromeResizeState? {
        didSet {
            if chromeResizeState == nil { clearChromePreview() }
        }
    }
    weak var chromePreviewLayer: CALayer?
    var isAnimatingChromeSizeChange = false
    var pendingFitWidthSessionID: UUID?
    var pendingFitHeightSessionID: UUID?
    var lastAppliedFitBoundsWidth: CGFloat = 0
    var lastAppliedFitBoundsHeight: CGFloat = 0
    var isDocumentRecenteringScheduled = false
    var isPDFLayoutMaintenanceScheduled = false
    weak var cachedPDFScrollView: NSScrollView?
    weak var cachedPDFDocumentView: NSView?
    var cachedPDFScrollBackgroundViews: [NSView] = []
    var cachedPDFPageViews: [NSView] = []
    var needsPDFPrivateViewDiscovery = true
    var pdfPrivateViewDiscoveryPassesRemaining = 2
    var pdfPrivateViewGeneration = 0
    var lastThemeFilterSignature: String?
    weak var observedPDFClipView: NSClipView?
    var lastObservedPDFClipBounds: NSRect?
    var isApplyingScrollClamp = false
    var lastSubmittedSearchKey: SubmittedSearchKey?
    var pendingFindNavigationAfterSearch: SubmittedSearchKey?
    struct PendingReadingPositionWriteback {
        let sessionID: UUID
        let position: ReadingPosition
        let scaleFactor: CGFloat
    }
    var pendingReadingPositionWriteback: PendingReadingPositionWriteback?
    var readingPositionWritebackWorkItem: DispatchWorkItem?
    static let readingPositionWritebackDelay: TimeInterval = 0.08
    var switchTitleToastHideWorkItem: DispatchWorkItem?
    var isReadingFocusModeEnabled = false
    var isHorizontalPanLocked = false
    var readingFocusSettings: ReadingFocusSettings = .default
    var targetSessionID: UUID? {
        willSet {
            guard newValue != targetSessionID else { return }
            endPDFEditing()
            if let epubReader {
                epubReader.detach()
                self.epubReader = nil
                pdfContainerView.fillsPageBackground = false
            }
        }
        didSet {
            guard oldValue != targetSessionID else { return }
            pendingFindNavigationAfterSearch = nil
            flushPendingReadingPositionWriteback()
            refreshDisplayedDocument()
        }
    }

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        self.readingFocusSettings = documentStore.appConfiguration.reader.readingFocus
        super.init(nibName: nil, bundle: nil)
        pdfView.mathPages = documentStore.mathPages
        title = L10n.text("Reader", "阅读器")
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

        pdfView.onLayoutCompleted = { [weak self] in
            self?.syncPDFMarginBackgroundAfterPDFKitLayout()
            self?.annotationInteraction.scheduleOverlayRefresh()
            self?.pdfEditor?.refreshGeometry()
        }
        pdfView.onInternalLinkNavigationRequested = { [weak self] destination in
            self?.referencePreview.dismissUnlessPinned()
            return self?.navigate(toInternalLink: destination) ?? false
        }
        pdfView.onInternalLinkPreviewRequested = { [weak self] destination, rect in
            guard let self else { return false }
            self.onFocusRequested?()
            self.annotationInteraction.clearPreview()
            self.annotationInteraction.dismissCommentEditor()
            return self.referencePreview.show(destination: destination, anchor: rect, in: self.pdfView)
        }
        pdfView.onInternalLinkSplitRequested = { [weak self] destination in
            self?.openInSplit(destination: destination, layout: .sideBySide) ?? false
        }
        referencePreview.onNavigate = { [weak self] destination in
            _ = self?.navigate(toInternalLink: destination)
        }
        referencePreview.onSplit = { [weak self] destination, layout in
            self?.openInSplit(destination: destination, layout: layout) ?? false
        }
        pdfContainerView.pageCounterView.onBeginEditing = { [weak self] in
            self?.onFocusRequested?()
        }
        pdfContainerView.pageCounterView.onGoToPage = { [weak self] pageIndex in
            self?.goToPage(pageIndex) ?? false
        }
        pdfContainerView.pageCounterView.onReturnFocus = { [weak self] in
            guard let self else { return }
            self.view.window?.makeFirstResponder(self.readingResponder)
        }
        pdfContainerView.configureSplitMenu = { [documentStore] menu in
            documentStore.appConfiguration.arrange(menu, for: .splitMenu)
        }
        pdfContainerView.onRestoreSplitZoom = { [weak self] in
            self?.onRestoreSplitZoomRequested?()
        }
        pdfContainerView.onEqualizeSplit = { [weak self] in
            self?.onEqualizeSplitRequested?()
        }
        pdfContainerView.onClosePane = { [weak self] in
            self?.onClosePaneRequested?()
        }
        pdfContainerView.onExitSplit = { [weak self] in
            self?.onExitSplitRequested?()
        }
        pdfView.onUserMagnificationRequested = { [weak self] event in
            if event.type == .magnify {
                self?.magnifyKeepingViewportCenter(with: event)
            } else {
                self?.beginUserMagnification()
            }
        }
        pdfView.onZoomInRequested = { [weak self] in self?.zoomIn() }
        pdfView.onZoomOutRequested = { [weak self] in self?.zoomOut() }
        pdfView.shouldAllowUserMagnification = { [weak self] in
            self?.shouldLockHorizontalPan == false
        }
        pdfView.onPointerMoved = { [weak self] event in
            guard let self, self.presentationOverlay.isPresentationEnabled == false else { return }
            self.annotationInteraction.handlePointerMoved(event)
        }
        pdfView.contextMenuProvider = { [weak self] event in
            self?.annotationInteraction.makeContextMenu(for: event)
        }
        pdfView.onMathCopyCompleted = { [weak self] result in
            if result.recognized == 0 {
                self?.showSwitchTitleToast(L10n.text("No formula recognized. Copied original text.", "未识别到公式，已复制原文"))
            } else if result.preserved > 0 {
                self?.showSwitchTitleToast(L10n.text("Uncertain parts kept as text", "无法确定的部分已保留原文"))
            }
        }
        annotationInteraction.onTranslateSelectionRequested = { [weak self] selection in
            guard let self, let sessionID = self.displayedSessionID else { return }
            _ = self.translationController.show(selection: selection, sessionID: sessionID, in: self.pdfView)
        }
        pdfView.onAnnotationActivationRequested = { [weak self] click in
            self?.annotationInteraction.activateAnnotation(at: click) ?? false
        }
        annotationInteraction.onFocusRequested = { [weak self] in
            self?.onFocusRequested?()
        }
        annotationInteraction.onCreateMarkupRequested = { [weak self] type in
            self?.createHighlightFromCurrentSelection(type: type)
        }
        annotationInteraction.onSendSelectionToCodexRequested = { [weak self] text in
            self?.onSendSelectionToCodexRequested?(text)
        }
        annotationInteraction.onSendPageImageToCodexRequested = { [weak self] image, pageNumber in
            self?.onSendPageImageToCodexRequested?(image, pageNumber)
        }
        annotationInteraction.shouldSuppressPreview = { [weak self] groupID in
            self?.shouldSuppressAnnotationPreview?(groupID) ?? false
        }
        pdfContainerView.readingFocusOverlay.pageBoundsProvider = { [weak self] point in
            self?.readingFocusPageBounds(at: point)
        }
        pdfContainerView.setReadingFocusSettings(readingFocusSettings)
        presentationOverlay.pdfView = pdfView
        presentationOverlay.onInteraction = { [weak self] in
            self?.onFocusRequested?()
            self?.exitHighlightMode()
            self?.annotationInteraction.clearPreview()
            self?.annotationInteraction.dismissCommentEditor()
            self?.referencePreview.close()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(highlightPreferencesDidChange),
            name: .highlightPreferencesDidChange, object: documentStore
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(prepareForPageChanges(_:)), name: .pdfPagesWillChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFViewPageChanged),
            name: Notification.Name.PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFViewScaleChanged),
            name: Notification.Name.PDFViewScaleChanged,
            object: pdfView
        )
        syncNightModeFromAppearance()
        (view as? ReaderSurfaceView)?.onAppearanceChanged = { [weak self] in
            self?.refreshThemeAppearance()
        }
        syncLocalEventMonitoring()
        refreshDisplayedDocument()
        configurePDFScrollBehaviorIfNeeded()
        applyReaderAppearance()
    }

    func syncNightModeFromAppearance() {
        let isDark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        readerState.isNightModeEnabled = isDark
    }

    /// Hidden secondary readers do not need four app-wide event taps. The
    /// workspace toggles this with pane visibility; calls are idempotent.
    func setLocalEventMonitoringEnabled(_ isEnabled: Bool) {
        guard wantsLocalEventMonitoring != isEnabled else { return }
        wantsLocalEventMonitoring = isEnabled
        guard isViewLoaded else { return }
        syncLocalEventMonitoring()
    }

    func syncLocalEventMonitoring() {
        if wantsLocalEventMonitoring {
            installLocalEventMonitoringIfNeeded()
        } else {
            referencePreview.close()
            removeLocalEventMonitoring()
        }
    }

    func installLocalEventMonitoringIfNeeded() {
        if leftMouseDownMonitor == nil {
            leftMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.annotationInteraction.dismissColorToolsIfOutside(event)
                    self?.requestFocusIfNeeded(event: event)
                }
                return event
            }
        }
        if leftMouseUpMonitor == nil {
            leftMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.applyHighlightOnMouseUpIfNeeded(event: event)
                }
                return event
            }
        }
        if panLockScrollMonitor == nil {
            // Strip horizontal deltas before PDFKit's scroll view sees them.
            panLockScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                var rewritten: NSEvent? = event
                MainActor.assumeIsolated {
                    rewritten = self.rewriteScrollEventIfNeeded(
                        event, pointerIsOverPDF: self.pointerEventIsOverPDFContent(event)
                    )
                }
                return rewritten
            }
        }
        if magnificationMonitor == nil {
            // PDFKit delivers trackpad pinch to its private document view.
            magnificationMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify]) { [weak self] event in
                guard let self else { return event }
                var rewritten: NSEvent? = event
                MainActor.assumeIsolated {
                    rewritten = self.rewriteMagnificationEvent(event)
                }
                return rewritten
            }
        }
    }

    nonisolated private func removeLocalEventMonitoring() {
        if let monitor = leftMouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            leftMouseDownMonitor = nil
        }
        if let monitor = leftMouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            leftMouseUpMonitor = nil
        }
        if let monitor = panLockScrollMonitor {
            NSEvent.removeMonitor(monitor)
            panLockScrollMonitor = nil
        }
        if let monitor = magnificationMonitor {
            NSEvent.removeMonitor(monitor)
            magnificationMonitor = nil
        }
    }

    private func updateNoticeLayout() {
        let inset = (view.window?.windowController as? MainWindowController)?.topControlsInset(for: view) ?? 0
        findBarView.setTopInset(inset)
        let page = pdfContainerView.frame
        var top = page.maxY - (findBarView.isHidden ? inset : 0) - 8
        if let tools = readingTools, !tools.isHidden, documentStore.appConfiguration.layout.pdfToolbar.edge == .top {
            top = min(top, view.convert(tools.bounds, from: tools).minY - 5)
        }
        // Never let a long filename contribute to the reader's minimum width.
        for notice in [highlightModeIndicator, switchTitleToastView] where !notice.isHidden {
            let width = min(notice.preferredWidth, floor(page.width * 0.72))
            top -= TabChrome.glassHeight
            notice.frame = NSRect(x: floor(page.midX - width / 2), y: top, width: width, height: TabChrome.glassHeight)
            top -= 5
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateNoticeLayout()
        guard epubReader == nil else { return }
        layoutPDFTools()
        guard !isAnimatingChromeSizeChange else { return }
        defer {
            syncPageCounter()
            publishViewportPosition()
        }
        presentationOverlay.refreshGeometry()
        if isAllPagesOverviewActive {
            reflowOverviewGrid()
        }
        syncPDFMarginBackgroundAfterPDFKitLayout()

        guard let session = targetSession(),
              displayedSessionID == session.id,
              pdfView.bounds.width > 0,
              pdfView.bounds.height > 0 else { return }

        guard session.scaleMode != .manual else {
            recenterDocumentViewIfNeeded()
            return
        }

        let isPending: Bool
        let boundsChanged: Bool
        switch session.scaleMode {
        case .fitWidth, .fitTextWidth:
            isPending = pendingFitWidthSessionID == session.id
            boundsChanged = abs(pdfView.bounds.width - lastAppliedFitBoundsWidth) > 0.5
                || session.displayMode.usesBookLayout
                    && abs(pdfView.bounds.height - lastAppliedFitBoundsHeight) > 0.5
        case .fitHeight:
            isPending = pendingFitHeightSessionID == session.id
            boundsChanged = abs(pdfView.bounds.height - lastAppliedFitBoundsHeight) > 0.5
        case .manual:
            isPending = false
            boundsChanged = false
        }
        guard isPending || boundsChanged else {
            recenterDocumentViewIfNeeded()
            return
        }

        // The outer PDFView can receive its final split-pane width before its
        // internal clip/document views do. Fit against the settled clip width.
        pdfView.layoutSubtreeIfNeeded()
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()

        switch session.scaleMode {
        case .fitTextWidth:
            applyFitTextWidth(for: session)
        case .fitWidth:
            pendingFitWidthSessionID = nil
            applyFitWidth(for: session)
        case .fitHeight:
            pendingFitHeightSessionID = nil
            lastAppliedFitBoundsHeight = pdfView.bounds.height
            applyFitHeight(for: session)
        case .manual:
            break
        }
        recenterDocumentViewIfNeeded()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        removeLocalEventMonitoring()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        referencePreview.close()
        flushPendingReadingPosition()
    }

    func flushPendingReadingPosition() {
        epubReader?.flushPosition()
        flushPendingReadingPositionWriteback()
    }

    var currentPosition: ReadingPosition? { currentReadingPosition() }

    @objc func translateSelection() {
        if let epubReader {
            onFocusRequested?()
            translationController.show(selectionIn: epubReader.textView)
            return
        }
        guard let selection = pdfView.currentSelection,
              let sessionID = displayedSessionID else { return }
        onFocusRequested?()
        _ = translationController.show(selection: selection, sessionID: sessionID, in: pdfView)
    }

    override func loadView() {
        let container = ReaderSurfaceView()
        container.onOpenURLs = { [weak self] urls in
            self?.onOpenURLsRequested?(urls)
        }
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.white.cgColor

        pdfContainerView.translatesAutoresizingMaskIntoConstraints = false

        pdfView.translatesAutoresizingMaskIntoConstraints = false
        pdfView.wantsLayer = true
        pdfView.autoScales = false
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = NSColor.white
        pdfView.isHidden = true
        // Page spacing is geometry; keep it identical across appearance changes.
        pdfView.displaysPageBreaks = !documentStore.appConfiguration.reader.seamlessPages
        pdfView.pageShadowsEnabled = false

        emptyStateErrorLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptyStateErrorLabel.textColor = NightModeStyle.secondaryTextColor
        emptyStateErrorLabel.alignment = .center
        emptyStateErrorLabel.maximumNumberOfLines = 0
        emptyStateErrorLabel.isHidden = true
        emptyStateErrorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        emptyStateContainer.orientation = .vertical
        emptyStateContainer.alignment = .centerX
        emptyStateContainer.spacing = 8
        emptyStateContainer.translatesAutoresizingMaskIntoConstraints = false
        emptyStateContainer.addArrangedSubview(emptyStateErrorLabel)

        highlightModeIndicator.identifier = .init("annotationModeNotice")
        switchTitleToastView.identifier = .init("documentTitleNotice")

        overviewGridView.translatesAutoresizingMaskIntoConstraints = false
        overviewGridView.isHidden = true
        overviewGridView.onPageSelected = { [weak self] pageIndex in
            self?.handleOverviewPageSelected(pageIndex)
        }

        overviewGridView.onCancel = { [weak self] in self?.setAllPagesOverviewActive(false) }
        overviewGridView.onMagnify = { [weak self] scale in self?.adjustOverviewZoom(scale: scale) }
        overviewGridView.onOrganize = { [weak self] in self?.organizePages() }
        overviewGridView.onToolbarEdgeChanged = { [weak self] in self?.reflowOverviewGrid(force: true) }

        findBarView.translatesAutoresizingMaskIntoConstraints = false
        findBarView.delegate = self
        findBarView.isHidden = true

        pdfContainerView.embedPDFView(pdfView)
        container.addSubview(pdfContainerView)
        annotationInteraction.install(in: container)
        container.addSubview(emptyStateContainer)
        blankPage.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(blankPage)
        container.addSubview(highlightModeIndicator)
        container.addSubview(switchTitleToastView)
        container.addSubview(overviewGridView)
        container.addSubview(findBarView)

        let pdfTop = pdfContainerView.topAnchor.constraint(equalTo: container.topAnchor)
        pdfContainerTopConstraint = pdfTop

        NSLayoutConstraint.activate([
            blankPage.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            blankPage.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            blankPage.topAnchor.constraint(equalTo: container.topAnchor),
            blankPage.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            pdfContainerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pdfContainerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pdfTop,
            pdfContainerView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            pdfView.leadingAnchor.constraint(equalTo: pdfContainerView.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: pdfContainerView.trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: pdfContainerView.topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: pdfContainerView.bottomAnchor),
            emptyStateContainer.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            emptyStateContainer.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            emptyStateContainer.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            emptyStateContainer.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -24),
            overviewGridView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overviewGridView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overviewGridView.topAnchor.constraint(equalTo: container.topAnchor),
            overviewGridView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            findBarView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            findBarView.topAnchor.constraint(equalTo: container.topAnchor),
            findBarView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        view = container
    }

    @discardableResult
    func triggerAnnotationShortcut(_ type: AnnotationMarkupType) -> Bool {
        guard presentationOverlay.isPresentationEnabled == false, let document = pdfView.document,
              document.canAddAnnotations else { return false }
        endPDFEditing()
        if isAllPagesOverviewActive { setAllPagesOverviewActive(false) }
        if highlightCurrentSelection(type: type) {
            return true
        }

        annotationInteraction.dismissColorTools()
        readerState.annotationMode = type
        updateHighlightModeIndicator()
        return false
    }

    func exitHighlightMode() {
        readerState.annotationMode = nil
        updateHighlightModeIndicator()
    }

    func setPresentationEnabled(_ enabled: Bool) {
        loadViewIfNeeded()
        if enabled {
            endPDFEditing()
            exitHighlightMode()
            annotationInteraction.clearPreview()
            annotationInteraction.dismissCommentEditor()
            referencePreview.close()
        }
        presentationOverlay.setPresentationEnabled(enabled)
        syncPDFTools()
        syncPageCounter()
        syncReadingFocusAvailability()
    }

    func handlePresentationShortcut(_ event: NSEvent) -> Bool {
        guard isAllPagesOverviewActive == false, pdfView.isHidden == false else { return false }
        return presentationOverlay.handleKeyEvent(event)
    }

    func exitPresentationTool() -> Bool {
        guard presentationOverlay.isPresentationEnabled,
              presentationOverlay.tool != .pointer else { return false }
        presentationOverlay.selectTool(.pointer)
        return true
    }

    @objc private func highlightPreferencesDidChange() {
        updateHighlightModeIndicator()
        annotationInteraction.refreshColorTools()
    }

    func setReadingFocusModeEnabled(_ enabled: Bool) {
        guard enabled != isReadingFocusModeEnabled else { return }
        isReadingFocusModeEnabled = enabled
        guard isViewLoaded else { return }
        syncReadingFocusAvailability()
    }

    func setReadingFocusSettings(_ settings: ReadingFocusSettings) {
        guard settings != readingFocusSettings else { return }
        readingFocusSettings = settings
        guard isViewLoaded else { return }
        pdfContainerView.setReadingFocusSettings(settings)
    }

    func setReadingFocusControlsPresented(_ isPresented: Bool, anchorPointInView: NSPoint? = nil) {
        let overlay = pdfContainerView.readingFocusOverlay
        let preferredPoint = anchorPointInView.map {
            pdfContainerView.readingFocusOverlay.convert($0, from: view)
        }
        let focusPoint: NSPoint?
        if isPresented {
            focusPoint = overlay.focusLocation
                ?? preferredPoint.flatMap { readingFocusPageBounds(at: $0) == nil ? nil : $0 }
                ?? visibleReadingFocusPageCenter()
        } else {
            focusPoint = nil
        }
        overlay.setFocusPinned(isPresented, at: focusPoint)
    }

    @discardableResult
    func addOrEditComment() -> Bool {
        annotationInteraction.addOrEditComment()
    }

    @discardableResult
    func removeHighlightUnderCursor() -> Bool {
        annotationInteraction.removeHighlightUnderCursor()
    }

    @discardableResult
    func undoLastHighlight() -> Bool {
        if presentationOverlay.isPresentationEnabled {
            presentationOverlay.undoCurrentPage()
            return true
        }
        guard let session = targetSession(),
              session.id == displayedSessionID else { return false }
        let didUndo = documentStore.undoLastHighlight(for: session.id)
        if didUndo {
            pdfView.needsDisplay = true
        }
        return didUndo
    }

    var hasUndoableHighlight: Bool {
        if presentationOverlay.isPresentationEnabled {
            return presentationOverlay.strokes.contains { $0.page === pdfView.currentPage }
        }
        guard let sessionID = targetSessionID else { return false }
        return documentStore.hasUndoableHighlight(for: sessionID)
    }

    var hasRedoableHighlight: Bool {
        guard presentationOverlay.isPresentationEnabled == false else { return false }
        guard let sessionID = targetSessionID else { return false }
        return documentStore.hasRedoableHighlight(for: sessionID)
    }

    @discardableResult
    func redoLastHighlight() -> Bool {
        guard presentationOverlay.isPresentationEnabled == false else { return false }
        guard let session = targetSession(),
              session.id == displayedSessionID else { return false }
        let didRedo = documentStore.redoLastHighlight(for: session.id)
        if didRedo {
            pdfView.needsDisplay = true
        }
        return didRedo
    }

    func refreshLanguage() {
        title = L10n.text("Reader", "阅读器")
        findBarView.refreshLanguage()
        if !blankPage.isHidden { refreshBlankPage() }
        updateHighlightModeIndicator()
        pdfContainerView.refreshStatusLanguage()
        presentationOverlay.refreshLanguage()
        referencePreview.content?.refreshLanguage()
    }

    func refreshThemeAppearance() {
        syncNightModeFromAppearance()
        lastThemeFilterSignature = nil
        applyReaderAppearance()
        syncPDFTools()
    }

    func saveAnnotations() throws {
        guard pdfEditor?.finishText() != false else { throw PDFToolError.staleDocument }
        guard let sessionID = targetSessionID else { return }
        try documentStore.saveAnnotations(for: sessionID)
    }

    var isFindBarVisible: Bool {
        findBarView.isHidden == false
    }

    func showFindBar(scope: SearchScope? = nil) {
        guard let container = view as NSView? else { return }
        let targetScope = scope ?? documentStore.searchScope(in: windowID)
        let targetOptions = documentStore.searchOptions(in: windowID)
        let selectedQuery = selectedSearchQuery()
        let query = selectedQuery ?? documentStore.searchQuery(in: windowID)
        documentStore.updateSearch(
            query: query,
            scope: targetScope,
            options: targetOptions,
            in: windowID
        )
        if let selectedQuery {
            lastSubmittedSearchKey = SubmittedSearchKey(
                query: selectedQuery,
                scope: targetScope,
                options: targetOptions
            )
        } else if query.isEmpty == false,
                  documentStore.searchSnapshot(in: windowID).totalMatches > 0 {
            // Re-opening Find with an existing query should treat Enter as "next".
            lastSubmittedSearchKey = SubmittedSearchKey(
                query: query,
                scope: targetScope,
                options: targetOptions
            )
        }
        onFocusRequested?()
        if findBarView.isHidden {
            findBarView.isHidden = false
            updateNoticeLayout()
            pdfContainerTopConstraint?.isActive = false
            pdfContainerTopConstraint = pdfContainerView.topAnchor.constraint(equalTo: findBarView.bottomAnchor)
            pdfContainerTopConstraint?.isActive = true
            container.layoutSubtreeIfNeeded()
        }
        findBarView.setScope(documentStore.searchScope(in: windowID))
        findBarView.setSearchOptions(documentStore.searchOptions(in: windowID))
        findBarView.setQuery(documentStore.searchQuery(in: windowID))
        syncFindBarStatus()
        findBarView.focusQueryField()
    }

    var selectedText: String? {
        if let epubReader { return epubReader.textView.selectedReaderText }
        guard let text = pdfView.currentSelection?.string.map(PDFTextSanitizer.sanitize),
              text.isEmpty == false else { return nil }
        return text
    }

    func selectedSearchQuery() -> String? {
        selectedText
    }

    func hideFindBar() {
        guard let container = view as NSView? else { return }
        guard findBarView.isHidden == false else { return }
        findBarView.isHidden = true
        pdfContainerTopConstraint?.isActive = false
        pdfContainerTopConstraint = pdfContainerView.topAnchor.constraint(equalTo: container.topAnchor)
        pdfContainerTopConstraint?.isActive = true
        container.layoutSubtreeIfNeeded()
        documentStore.clearSearch(in: windowID)
        clearSearchResults()
        lastSubmittedSearchKey = nil
        pendingFindNavigationAfterSearch = nil
        view.window?.makeFirstResponder(readingResponder)
    }

    func updateFindStatus(matchIndex: Int?, totalMatches: Int) {
        guard isFindBarVisible else { return }
        findBarView.setStatus(matchIndex: matchIndex, totalMatches: totalMatches)
    }

    func syncFindBarStatus() {
        guard isFindBarVisible else { return }
        findBarView.setQuery(documentStore.searchQuery(in: windowID))
        findBarView.setScope(documentStore.searchScope(in: windowID))
        findBarView.setStatus(
            matchIndex: nil,
            totalMatches: documentStore.searchSnapshot(in: windowID).totalMatches
        )
    }

    @objc private func prepareForPageChanges(_ notification: Notification) {
        guard let mapping = notification.userInfo?["mapping"] as? PDFPageMapping else { return }
        func updated(_ entry: NavigationHistoryEntry) -> NavigationHistoryEntry? {
            guard notification.affects(sessionID: entry.sessionID),
                  case .pdf(let position) = entry.location else { return entry }
            let old = position.pageIndex
            guard mapping.newIndex.indices.contains(old), let index = mapping.newIndex[old] else { return nil }
            return NavigationHistoryEntry(sessionID: entry.sessionID, position: .init(pageIndex: index, point: position.point))
        }
        navigationBackStack = navigationBackStack.compactMap(updated)
        navigationForwardStack = navigationForwardStack.compactMap(updated)
        guard let document = notification.object as? PDFDocument, document === pdfView.document else { return }
        endPDFEditing()
        // PDFView retains page views and selections indexed by the old page order.
        // Detach all viewports before PDFKit mutates the shared document.
        flushPendingReadingPositionWriteback()
        historyNavigationEpoch = 0
        referencePreview.close()
        translationController.close()
        annotationInteraction.sessionDidChange()
        isApplyingStoreState = true
        pdfView.setReaderDocument(nil)
        isApplyingStoreState = false
        markPDFPrivateViewTreeDirty(resetRoots: true)
    }

    @objc
    func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else {
            // Recent files are shared even when the document opened in another window.
            if !blankPage.isHidden, notification.documentStoreChange.contains(.recentFiles) { refreshBlankPage() }
            return
        }
        if notification.documentStoreChange.containsOnly([.readingPosition, .annotations]),
           let sessionID = displayedSessionID ?? targetSessionID, !notification.affects(sessionID: sessionID) { return }
        if notification.documentStoreChange.containsOnly(.search) {
            syncFindBarStatus()
            completePendingFindNavigationIfNeeded()
            return
        }
        guard notification.isOnlySidebarChromeChange == false else { return }
        // Store notifications are synchronous; do not sample PDFKit while a
        // programmatic document/viewport restore is still settling.
        guard isApplyingStoreState == false else { return }
        // Cmd+[ / ] already moved the view and set displayedReadingPosition to the
        // intentional target. Do not sample lagging live geometry over that target.
        if isNavigatingHistory {
            if notification.isOnlyReadingPositionChange == false {
                syncFindBarStatus()
            }
            return
        }
        // Settings can arrive between scrolling and its delayed writeback.
        // Commit that viewport before comparing it with the stored position.
        if notification.documentStoreChange.containsOnly(.appearance) {
            flushPendingReadingPositionWriteback()
        }
        // Annotation-only changes redraw in place; replaying a stale store
        // position here can undo a page turn whose writeback is still pending.
        if notification.documentStoreChange.containsOnly(.annotations) == false,
           syncDisplayedStateWithoutRefreshIfPossible() == false {
            refreshDisplayedDocument()
        }
        if notification.documentStoreChange.contains(.appearance) {
            syncPDFTools()
            syncPageCounter()
            if !documentStore.appConfiguration.reader.showDocumentTitleOnSwitch,
               let title = targetSession()?.title,
               switchTitleToastView.label.stringValue == title {
                hideSwitchTitleToast(immediately: true)
            }
        }
        if notification.documentStoreChange.contains(.annotations),
           let sessionID = displayedSessionID, notification.affects(sessionID: sessionID),
           notification.annotationPages?.isEmpty != true {
            let pages = notification.annotationPages
            pdfEditor?.refresh()
            if isAllPagesOverviewActive {
                overviewGridView.organizer?.refresh()
                if notification.documentStoreChange.containsOnly(.annotations) {
                    overviewGridView.reloadPageImages(pages)
                }
            }
            for page in pdfView.visiblePages {
                if let pages, let document = page.document, !pages.contains(document.index(for: page)) { continue }
                pdfView.annotationsChanged(on: page)
            }
            annotationInteraction.refreshColorTools()
            annotationInteraction.scheduleOverlayRefresh()
        }
        // Page/zoom writeback does not change find results; skip search recompute.
        if notification.isOnlyReadingPositionChange == false {
            syncFindBarStatus()
        }
        if notification.documentStoreChange.contains(.search) {
            completePendingFindNavigationIfNeeded()
        }
    }

    func completePendingFindNavigationIfNeeded() {
        guard let pendingKey = pendingFindNavigationAfterSearch else { return }
        let snapshot = documentStore.searchSnapshot(in: windowID)
        guard snapshot.isSearching == false,
              snapshot.query == pendingKey.query,
              snapshot.scope == pendingKey.scope,
              snapshot.options == pendingKey.options else { return }
        pendingFindNavigationAfterSearch = nil
        guard snapshot.totalMatches > 0 else { return }
        onFindActionRequested?(.activateNext)
    }

    @objc
    func handlePDFViewPageChanged(_ notification: Notification) {
        pdfEditor?.refreshGeometry()
        syncPageCounter()
        annotationInteraction.scheduleOverlayRefresh()
        presentationOverlay.refreshGeometry()
        referencePreview.dismissUnlessPinned()
        annotationInteraction.clearPreview()
        markPDFPrivateViewTreeDirty()
        guard isApplyingStoreState == false,
              isAnimatingChromeSizeChange == false,
              isNavigatingHistory == false,
              let session = targetSession(),
              session.id == displayedSessionID else { return }

        // A page boundary is a durable navigation stop. Commit any trailing
        // scroll sample from the previous page before recording the new page.
        flushPendingReadingPositionWriteback()

        guard let page = pdfView.currentPage,
              let document = pdfView.document else { return }
        let pageIndex = document.index(for: page)
        // Preserve the visible top anchor across continuous page boundaries.
        let position: ReadingPosition
        if let live = currentReadingPosition(),
           positionBelongsToCurrentSpread(
               live, currentPageIndex: pageIndex, session: session, document: document
           ) {
            position = live
        } else {
            let bounds = page.bounds(for: pdfView.displayBox)
            position = ReadingPosition(
                pageIndex: pageIndex,
                point: NSPoint(x: bounds.minX, y: bounds.maxY)
            )
        }

        displayedReadingPosition = position
        documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
        publishViewportPosition()
        if session.scaleMode == .fitTextWidth, session.lastReadPosition.pageIndex != pageIndex {
            pendingFitWidthSessionID = session.id
            view.needsLayout = true
        }
        completeExternalNavigation(
            target: NavigationHistoryEntry(sessionID: session.id, position: position)
        )
    }

    @objc
    func handlePDFViewScaleChanged(_ notification: Notification) {
        annotationInteraction.scheduleOverlayRefresh()
        presentationOverlay.refreshGeometry()
        markPDFPrivateViewTreeDirty()
        guard isApplyingProgrammaticScale == false,
              isApplyingStoreState == false,
              isAnimatingChromeSizeChange == false,
              let session = targetSession(),
              session.id == displayedSessionID else { return }

        flushPendingReadingPositionWriteback()

        // PDFKit uses the same notification for user zoom and layout-driven scale
        // changes. Trackpad pinch is pinned to manual by the magnification
        // monitor / currentEvent; geometry changes keep the requested fit mode.
        if isUserMagnificationEvent(NSApp.currentEvent) {
            guard shouldLockHorizontalPan == false else { return }
            beginUserMagnification()
        } else if schedulePendingFit(for: session) {
            return
        }

        documentStore.setScaleMode(.manual, scaleFactor: pdfView.scaleFactor, for: session.id)

        if let position = currentReadingPosition() {
            documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
        }
    }

    func magnifyKeepingViewportCenter(with event: NSEvent) {
        guard shouldLockHorizontalPan == false,
              isAllPagesOverviewActive == false,
              pdfView.isHidden == false,
              let session = targetSession(),
              session.id == displayedSessionID,
              let documentView = pdfView.documentView,
              let anchor = captureViewportAnchor() else { return }
        flushPendingReadingPositionWriteback()
        beginUserMagnification()
        let wasApplyingStoreState = isApplyingStoreState
        isApplyingStoreState = true
        defer { isApplyingStoreState = wasApplyingStoreState }
        // Keep PDFKit's native gesture scaling and fit-size resistance, then
        // restore the same center used by explicit zoom commands.
        isApplyingProgrammaticScale = true
        documentView.magnify(with: event)
        isApplyingProgrammaticScale = false
        applyProgrammaticScale(pdfView.scaleFactor, viewportAnchor: anchor)
        if let position = currentReadingPosition() {
            displayedReadingPosition = position
            documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
        }
        publishViewportPosition()
    }

    func isUserMagnificationEvent(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        switch event.type {
        case .magnify, .smartMagnify:
            return true
        case .scrollWheel:
            // Preview-style Option/Command+scroll zoom. Only consulted when
            // PDFKit has already changed scaleFactor.
            return event.modifierFlags.contains(.option)
                || event.modifierFlags.contains(.command)
        default:
            return false
        }
    }

    func beginUserMagnification() {
        guard shouldLockHorizontalPan == false,
              let session = targetSession(),
              session.id == displayedSessionID else { return }
        pendingFitWidthSessionID = nil
        pendingFitHeightSessionID = nil
        lastAppliedFitBoundsWidth = 0
        lastAppliedFitBoundsHeight = 0
        displayedScaleMode = .manual
        guard session.scaleMode != .manual else { return }
        documentStore.setScaleMode(.manual, scaleFactor: pdfView.scaleFactor, for: session.id)
    }

    func applyHighlightOnMouseUpIfNeeded(event: NSEvent) {
        guard presentationOverlay.isPresentationEnabled == false,
              pdfContainerView.areaSelectionOverlay.isSelecting == false,
              !event.modifierFlags.contains(.control),
              readerState.isAnnotationModeEnabled,
              isApplyingHighlightSelection == false,
              let window = pdfView.window,
              event.window === window else { return }

        guard pointerEventIsOverPDFContent(event) else { return }
        guard let annotationMode = readerState.annotationMode else { return }
        _ = highlightCurrentSelection(type: annotationMode)
    }

    func requestFocusIfNeeded(event: NSEvent) {
        guard let window = view.window,
              event.window === window else { return }
        let location = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(location) else { return }
        onFocusRequested?()
    }

    private func refreshBlankPage() {
        blankPage.update(configuration: documentStore.appConfiguration, recentURLs: documentStore.recentDocumentURLs)
    }

    func showDefaultEmptyState() {
        refreshBlankPage()
        blankPage.isHidden = false
        emptyStateErrorLabel.stringValue = ""
        emptyStateErrorLabel.isHidden = true
        emptyStateContainer.isHidden = true
        pdfView.isHidden = true
    }

    func showErrorEmptyState(_ message: String) {
        emptyStateErrorLabel.stringValue = message
        emptyStateErrorLabel.isHidden = false
        setEmptyStateVisible(true)
    }

    func setEmptyStateVisible(_ visible: Bool) {
        blankPage.isHidden = true
        emptyStateContainer.isHidden = !visible
        if visible {
            pdfView.isHidden = true
        }
    }

    private func showEPUB(_ session: DocumentSession) {
        clearDisplayedDocument(displayedSessionID: session.id)
        setEmptyStateVisible(false)
        exitHighlightMode()
        let reader = EPUBReader(session: session, store: documentStore, windowID: windowID)
        epubReader = reader
        reader.onJump = { [weak self, id = session.id] origin in
            guard let self else { return }
            self.recordNavigationOrigin(.init(sessionID: self.historySessionID(for: id), location: .epub(origin)))
        }
        reader.onNotice = { [weak self] message in self?.showSwitchTitleToast(message) }
        reader.onStatusChange = { [weak self] in
            self?.syncPageCounter()
            self?.syncReadingFocusAvailability()
        }
        reader.onTranslate = { [weak self] in self?.translateSelection() }
        reader.translatesAutoresizingMaskIntoConstraints = false
        pdfContainerView.addSubview(reader, positioned: .above, relativeTo: pdfView)
        NSLayoutConstraint.activate([
            reader.topAnchor.constraint(equalTo: pdfContainerView.topAnchor),
            reader.leadingAnchor.constraint(equalTo: pdfContainerView.leadingAnchor),
            reader.trailingAnchor.constraint(equalTo: pdfContainerView.trailingAnchor),
            reader.bottomAnchor.constraint(equalTo: pdfContainerView.bottomAnchor, constant: -36),
        ])
        pdfContainerView.fillsPageBackground = true
        if view.window?.firstResponder === pdfView { view.window?.makeFirstResponder(reader.textView) }
    }

    func refreshDisplayedDocument() {
        guard isViewLoaded else { return }
        if epubReader != nil { return }
        defer {
            syncPDFTools()
            annotationInteraction.activeSessionID = displayedSessionID
            presentationOverlay.refreshGeometry()
            annotationInteraction.scheduleOverlayRefresh()
            syncPageCounter()
            publishViewportPosition()
        }

        if displayedSessionID != targetSessionID {
            chromeResizeState = nil
            pdfContainerView.pageCounterView.cancelEditing(restoreFocus: true)
            lastPublishedViewport = nil
            resetVerticalPageGesture()
            applyHorizontalPanLock(false)
            presentationOverlay.resetDocument()
            referencePreview.close()
            annotationInteraction.sessionDidChange()
            resetBookPageTurnState()
        }

        guard let session = targetSession(), session.isBlank == false else {
            clearDisplayedDocument(displayedSessionID: targetSession()?.id)
            return
        }
        if session.isEPUB {
            showEPUB(session)
            return
        }

        let previousSessionID = displayedSessionID
        let isNewSession = displayedSessionID != session.id
        let isDisplayModeTransition = !isNewSession && displayedDisplayMode != nil
            && displayedDisplayMode != session.displayMode
        let pageSpacingChanged = pdfView.displaysPageBreaks == documentStore.appConfiguration.reader.seamlessPages
        let modeTransitionPosition = (isDisplayModeTransition || pageSpacingChanged) && !isNewSession
            ? currentReadingPosition() : nil
        let liveReadingPosition = isNewSession ? nil : liveReadingPositionForReload()
        let document: PDFDocument
        do {
            document = try documentStore.pdfDocument(for: session.id)
        } catch {
            setAllPagesOverviewActive(false)
            referencePreview.close()
            pdfView.setReaderDocument(nil)
            markPDFPrivateViewTreeDirty(resetRoots: true)
            pdfView.isHidden = true
            syncReadingFocusAvailability()
            showErrorEmptyState(error.localizedDescription)
            displayedSessionID = session.id
            return
        }
        var refreshedSession = targetSession() ?? session
        let documentChanged = isNewSession || pdfView.document !== document
        let reloadedLivePosition = documentChanged && !isNewSession
            ? liveReadingPosition.flatMap { clampedReadingPosition($0, in: document) }
            : nil
        let targetReadingPosition = reloadedLivePosition ?? modeTransitionPosition ?? refreshedSession.lastReadPosition

        isApplyingStoreState = true
        defer { isApplyingStoreState = false }

        if !isNewSession && (isDisplayModeTransition || pageSpacingChanged) {
            // The queued scroll sample predates this layout. Preserve the live
            // top-of-viewport anchor and prevent that sample from restoring an old scale.
            readingPositionWritebackWorkItem?.cancel()
            readingPositionWritebackWorkItem = nil
            pendingReadingPositionWriteback = nil
            documentStore.updateReadingPosition(targetReadingPosition, scaleFactor: pdfView.scaleFactor, for: refreshedSession.id)
            if isDisplayModeTransition && refreshedSession.scaleMode == .manual {
                documentStore.setScaleMode(.fitWidth, scaleFactor: pdfView.scaleFactor, for: refreshedSession.id)
            }
            refreshedSession = targetSession() ?? refreshedSession
        }

        if documentChanged {
            endPDFEditing()
            applyHorizontalPanLock(false)
            presentationOverlay.resetDocument()
            referencePreview.close()
            resetBookPageTurnState()
            pdfView.setReaderDocument(document)
            markPDFPrivateViewTreeDirty(resetRoots: true)
            displayedSessionID = refreshedSession.id
            displayedReadingPosition = nil
            displayedDisplayMode = nil
            displayedScaleMode = nil
        }

        if pageSpacingChanged {
            pdfView.displaysPageBreaks = !documentStore.appConfiguration.reader.seamlessPages
            pdfView.layoutDocumentView()
            pdfView.layoutSubtreeIfNeeded()
            markPDFPrivateViewTreeDirty()
        }
        let displayModeChanged = applyDisplayModeIfNeeded(refreshedSession)
        applyScaleIfNeeded(refreshedSession)
        applyReadingPositionIfNeeded(
            targetReadingPosition,
            force: documentChanged || displayModeChanged || pageSpacingChanged
        )
        applyHorizontalPanLock(documentStore.effectiveHorizontalPanLock(for: refreshedSession))
        if let reloadedLivePosition,
           reloadedLivePosition != refreshedSession.lastReadPosition {
            documentStore.updateReadingPosition(
                reloadedLivePosition,
                scaleFactor: pdfView.scaleFactor,
                for: refreshedSession.id
            )
        }
        configurePDFScrollBehaviorIfNeeded()
        applyReaderAppearance()

        if isAllPagesOverviewActive {
            if documentChanged {
                configureOverview(document: document)
            }
            pdfContainerView.isHidden = true
            syncReadingFocusAvailability()
            setEmptyStateVisible(false)
        } else {
            pdfView.isHidden = false
            syncReadingFocusAvailability()
            setEmptyStateVisible(false)
        }
        if isNewSession, previousSessionID != nil,
           documentStore.appConfiguration.reader.showDocumentTitleOnSwitch {
            showSwitchTitleToast(refreshedSession.title)
        }
    }

    func clearDisplayedDocument(displayedSessionID sessionID: UUID?) {
        setAllPagesOverviewActive(false)
        referencePreview.close()
        pdfView.setReaderDocument(nil)
        markPDFPrivateViewTreeDirty(resetRoots: true)
        pdfView.isHidden = true
        syncReadingFocusAvailability()
        showDefaultEmptyState()
        displayedSessionID = sessionID
        displayedReadingPosition = nil
        displayedDisplayMode = nil
        displayedScaleMode = nil
        pdfView.highlightedSelections = nil
        pdfView.currentSelection = nil
        hideSwitchTitleToast(immediately: true)
    }

    func syncDisplayedStateWithoutRefreshIfPossible() -> Bool {
        if epubReader != nil { return true }
        guard let session = targetSession(),
              session.id == displayedSessionID,
              let document = documentStore.loadedPDFDocument(for: session.id),
              pdfView.document === document,
              pdfView.displaysPageBreaks == !documentStore.appConfiguration.reader.seamlessPages,
              displayedDisplayMode == session.displayMode else { return false }

        updatePanLockIndicator()
        if isHorizontalPanLocked != documentStore.effectiveHorizontalPanLock(for: session) {
            applyHorizontalPanLock(documentStore.effectiveHorizontalPanLock(for: session))
            // A Lock-only change must not sample the viewport while its constraint settles.
            // A simultaneous scale command still needs the checks below.
            if displayedScaleMode == session.scaleMode,
               abs(pdfView.scaleFactor - session.zoomScale) <= 0.001 {
                return true
            }
        }

        guard let livePosition = currentReadingPosition() else { return false }

        // A store-issued manual zoom is a command to this view. Native zoom
        // events publish their scale before the store notifies its observers.
        if session.scaleMode == .manual,
           displayedScaleMode != .manual || abs(pdfView.scaleFactor - session.zoomScale) > 0.001 {
            return false
        }

        if let displayedReadingPosition,
           readingPosition(displayedReadingPosition, differsFrom: session.lastReadPosition),
           readingPosition(livePosition, differsFrom: session.lastReadPosition) {
            return false
        }

        guard let liveScaleMode = liveScaleMode(for: session, liveScale: pdfView.scaleFactor) else { return false }

        if syncLiveViewportStateToStoreIfNeeded(for: session, livePosition: livePosition, liveScaleMode: liveScaleMode) {
            return true
        }

        displayedScaleMode = liveScaleMode
        displayedReadingPosition = livePosition
        return true
    }

    func liveScaleMode(for session: DocumentSession, liveScale: CGFloat) -> ReaderScaleMode? {
        switch session.scaleMode {
        case .fitTextWidth:
            return displayedScaleMode == .fitTextWidth ? .fitTextWidth : nil
        case .manual:
            return .manual
        case .fitHeight:
            guard let targetScaleFactor = fitHeightScaleFactor(for: session) else { return nil }
            if abs(liveScale - targetScaleFactor) <= 0.001 {
                return .fitHeight
            }
            return nil
        case .fitWidth:
            guard let targetScaleFactor = fitWidthScaleFactor(for: session) else { return nil }
            if abs(liveScale - targetScaleFactor) <= 0.001 {
                return .fitWidth
            }
            return nil
        }
    }

    func syncLiveViewportStateToStoreIfNeeded(
        for session: DocumentSession,
        livePosition: ReadingPosition,
        liveScaleMode: ReaderScaleMode
    ) -> Bool {
        let liveScale = pdfView.scaleFactor
        let needsModeSync = session.scaleMode != liveScaleMode
        let needsScaleSync = abs(session.zoomScale - liveScale) > 0.001

        // After programmatic jump / history navigate, displayed + store already agree
        // on the intentional target while the clip view can still report the previous
        // page for a beat. Block only that lagging position writeback; scale may still sync.
        let livePositionIsLagging =
            displayedReadingPosition.map {
                readingPosition($0, differsFrom: session.lastReadPosition) == false
                    && readingPosition(livePosition, differsFrom: session.lastReadPosition)
            } ?? false
        let needsPositionSync =
            livePositionIsLagging == false
            && readingPosition(session.lastReadPosition, differsFrom: livePosition)

        guard needsModeSync || needsScaleSync || needsPositionSync else {
            return livePositionIsLagging
        }

        // Publish one viewport transaction. Notifications are synchronous, so
        // this reader must not sample its unsettled geometry from its own echo.
        let wasApplying = isApplyingStoreState
        isApplyingStoreState = true
        defer { isApplyingStoreState = wasApplying }

        displayedScaleMode = liveScaleMode
        if needsPositionSync {
            displayedReadingPosition = livePosition
        }

        if needsModeSync {
            documentStore.setScaleMode(liveScaleMode, scaleFactor: liveScale, for: session.id)
        }
        if needsScaleSync || needsPositionSync {
            let position = needsPositionSync ? livePosition : session.lastReadPosition
            documentStore.updateReadingPosition(position, scaleFactor: liveScale, for: session.id)
        }
        return true
    }

    func readingPosition(_ lhs: ReadingPosition, differsFrom rhs: ReadingPosition) -> Bool {
        guard lhs.pageIndex == rhs.pageIndex else { return true }
        return abs(lhs.point.x - rhs.point.x) > 0.5 || abs(lhs.point.y - rhs.point.y) > 0.5
    }

    func applySearchResults(_ selections: [PDFSelection], selectedMatchIndex: Int?) {
        pdfView.highlightedSelections = selections
        guard let selectedMatchIndex,
              selections.indices.contains(selectedMatchIndex) else {
            // Leave currentSelection alone when no explicit index — find-next may
            // have just called go(to:) and a store refresh must not wipe it.
            return
        }
        pdfView.setCurrentSelection(selections[selectedMatchIndex], animate: false)
    }

    func clearSearchResults() {
        pdfView.highlightedSelections = nil
        pdfView.currentSelection = nil
    }

    func go(to selection: PDFSelection, recordHistory: Bool = true, setSelection: Bool = true) {
        guard let page = selection.pages.first,
              let document = pdfView.document else { return }
        let pageIndex = document.index(for: page)
        guard pageIndex >= 0, pageIndex < document.pageCount else { return }
        let bounds = selection.bounds(for: page)
        let targetPosition = ReadingPosition(
            pageIndex: pageIndex,
            point: NSPoint(x: bounds.minX, y: bounds.maxY)
        )
        if displayedReadingPosition == targetPosition {
            if setSelection {
                pdfView.setCurrentSelection(selection, animate: false)
            } else {
                pdfView.currentSelection = nil
            }
            return
        }
        if recordHistory {
            recordNavigationHistoryBeforeJump()
        }
        if setSelection {
            pdfView.setCurrentSelection(selection, animate: false)
        } else {
            pdfView.currentSelection = nil
        }
        applyProgrammaticDestination(page: page, point: targetPosition.point, storePosition: targetPosition)
        if setSelection == false {
            pdfView.currentSelection = nil
        }
    }

    func focus(on highlight: DocumentHighlightGroup) {
        if let selection = highlight.primarySelection {
            go(to: selection, setSelection: false)
            annotationInteraction.showFocusPulse(for: highlight)
            return
        }

        guard pdfView.document?.page(at: highlight.pageIndex) != nil else { return }
        _ = jumpToPage(highlight.pageIndex, recordHistory: true)
        annotationInteraction.showFocusPulse(for: highlight)
    }

    @discardableResult
    func highlightCurrentSelection(type: AnnotationMarkupType = .highlight) -> Bool {
        createHighlightFromCurrentSelection(type: type) != nil
    }

    func createHighlightFromCurrentSelection(
        type: AnnotationMarkupType = .highlight
    ) -> DocumentHighlightGroup? {
        guard let session = targetSession(),
              session.id == displayedSessionID,
              let document = pdfView.document, document.canAddAnnotations,
              let selection = pdfView.currentSelection,
              selection.pages.allSatisfy({ $0.document === document }),
              HighlightService.selectionContainsText(selection) else { return nil }

        isApplyingHighlightSelection = true
        defer { isApplyingHighlightSelection = false }

        let appliedRecords = HighlightService.applyHighlight(
            to: selection,
            color: NightModeStyle.highlightColor(
                for: currentHighlightColor,
                appearance: view.effectiveAppearance
            ),
            type: type
        )
        guard appliedRecords.isEmpty == false else { return nil }

        flushPendingReadingPositionWriteback()
        // PDFKit can miss the scale notification. Save the live zoom without replaying a stale position.
        if displayedScaleMode == .manual, session.scaleMode == .manual {
            let wasApplying = isApplyingStoreState
            isApplyingStoreState = true
            documentStore.setScaleMode(.manual, scaleFactor: pdfView.scaleFactor, for: session.id)
            isApplyingStoreState = wasApplying
        }
        documentStore.noteHighlightsAdded(appliedRecords, for: session.id)
        pdfView.currentSelection = nil
        return HighlightService.buildHighlightGroups(from: appliedRecords).first
    }

    func applyReaderAppearance() {
        epubReader?.refreshTheme()
        annotationInteraction.refreshThemeAppearance()
        pdfEditor?.refreshGeometry()
        pdfEditor?.refresh()
        readingTools?.refresh()
        presentationOverlay.refreshThemeAppearance(usesGlass: documentStore.appConfiguration.layout.usesGlass)
        let isNightModeEnabled = readerState.isNightModeEnabled
        let appearance = view.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            let pageBackground = NightModeStyle.readerBackdropColor
            let usesFlatPDFChrome = NightModeStyle.prefersFlatPDFChrome(for: appearance)
            let showsPageShadows = !isNightModeEnabled && !usesFlatPDFChrome
                && !documentStore.appConfiguration.reader.seamlessPages
            if pdfView.pageShadowsEnabled != showsPageShadows {
                pdfView.pageShadowsEnabled = showsPageShadows
            }
            view.layer?.backgroundColor = pageBackground.cgColor
            pdfView.backgroundColor = .clear
            pdfView.layer?.backgroundColor = NSColor.clear.cgColor
            emptyStateErrorLabel.textColor = NightModeStyle.secondaryTextColor
            blankPage.refreshTheme()
        }
        overviewGridView.refreshTheme()
        if emptyStateContainer.isHidden, pdfView.document != nil {
            pdfView.isHidden = false
        }
        pdfContainerView.usesGlass = documentStore.appConfiguration.layout.usesGlass
        pdfContainerView.setNightModeEnabled(isNightModeEnabled)
        findBarView.refreshChromeColors(usesGlass: documentStore.appConfiguration.layout.usesGlass)
        updateSwitchTitleToastAppearance()
        applyThemeFilter()
        syncPDFMarginBackgroundAfterPDFKitLayout()
        updateHighlightModeIndicator()
        updatePanLockIndicator()
    }

    func syncReadingFocusAvailability() {
        presentationOverlay.refreshGeometry()
        let isAvailable = isAllPagesOverviewActive == false
            && presentationOverlay.isPresentationEnabled == false
            && pdfEditor == nil
            && isReadingFocusModeEnabled
            && pdfContainerView.isHidden == false
            && (epubReader?.excerpt != nil || (!pdfView.isHidden && pdfView.document != nil))
        pdfContainerView.setReadingFocusEnabled(isAvailable)
    }

    func readingFocusPageBounds(at point: NSPoint) -> NSRect? {
        let overlay = pdfContainerView.readingFocusOverlay
        if let epubReader {
            return overlay.convert(epubReader.bounds, from: epubReader)
        }
        let pointInPDF = pdfView.convert(point, from: overlay)
        guard pdfView.bounds.contains(pointInPDF),
              let page = pdfView.page(for: pointInPDF, nearest: false) else { return nil }
        let pageBoundsInPDF = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
        return overlay.convert(pageBoundsInPDF, from: pdfView)
    }

    func visibleReadingFocusPageCenter() -> NSPoint? {
        let overlay = pdfContainerView.readingFocusOverlay
        if let epubReader {
            return overlay.convert(NSPoint(x: epubReader.bounds.midX, y: epubReader.bounds.midY), from: epubReader)
        }
        let page = pdfView.currentPage
            ?? pdfView.page(
                for: NSPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY),
                nearest: true
            )
        guard let page else { return nil }
        let pageBoundsInPDF = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
        let pageBounds = overlay.convert(pageBoundsInPDF, from: pdfView)
        let visibleBounds = pageBounds.intersection(overlay.bounds)
        guard visibleBounds.isNull == false,
              visibleBounds.width > 0,
              visibleBounds.height > 0 else { return nil }
        return NSPoint(x: visibleBounds.midX, y: visibleBounds.midY)
    }

    func showSwitchTitleToast(_ title: String) {
        switchTitleToastHideWorkItem?.cancel()
        switchTitleToastView.label.stringValue = title
        updateSwitchTitleToastAppearance()
        switchTitleToastView.layer?.removeAllAnimations()
        switchTitleToastView.isHidden = false
        updateNoticeLayout()
        switchTitleToastView.alphaValue = 1

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.hideSwitchTitleToast(immediately: false)
            }
        }
        switchTitleToastHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: workItem)
    }

    func hideSwitchTitleToast(immediately: Bool) {
        switchTitleToastHideWorkItem?.cancel()
        switchTitleToastHideWorkItem = nil

        guard !immediately, ReaderPaneMotion.isEnabled(in: view) else {
            switchTitleToastView.alphaValue = 0
            switchTitleToastView.isHidden = true
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            switchTitleToastView.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.switchTitleToastView.alphaValue == 0 else { return }
                self.switchTitleToastView.isHidden = true
            }
        }
    }

    func updateSwitchTitleToastAppearance() {
        switchTitleToastView.refresh(usesGlass: documentStore.appConfiguration.layout.usesGlass)
    }

    func updateHighlightModeIndicator() {
        defer { updateNoticeLayout() }
        guard let mode = readerState.annotationMode, isFocusedReader else {
            highlightModeIndicator.isHidden = true
            return
        }
        highlightModeIndicator.isHidden = false
        highlightModeIndicator.label.stringValue = mode.modeTitle
        highlightModeIndicator.refresh(
            usesGlass: documentStore.appConfiguration.layout.usesGlass,
            color: NightModeStyle.highlightColor(for: currentHighlightColor, appearance: view.effectiveAppearance)
        )
    }

    func updatePanLockIndicator() {
        pdfContainerView.updatePanLock(
            locked: isHorizontalPanLocked,
            global: documentStore.appConfiguration.reader.globalHorizontalPanLock
        )
    }

    func applyThemeFilter() {
        referencePreview.applyTheme()
        translationController.refreshThemeAppearance()
        discoverPDFPrivateViewsIfNeeded()
        let appearance = view.effectiveAppearance
        let signature = "\(appearance.name.rawValue)|\(readerState.isNightModeEnabled)|\(pdfPrivateViewGeneration)"
        guard signature != lastThemeFilterSignature else { return }
        lastThemeFilterSignature = signature
        let filters = NightModeStyle.makePDFContentFilters(for: appearance)
        pdfView.contentFilters = filters
        pdfDocumentView()?.contentFilters = []
        for pageView in pdfPageViews() {
            pageView.contentFilters = []
            pageView.layer?.filters = []
        }
    }

}

#if DEBUG
extension ReaderViewController {
    var testingIsAnimatingChromeSizeChange: Bool { isAnimatingChromeSizeChange }
}
#endif

extension ReaderViewController {
    var testingSwitchTitleToastTitle: String {
        switchTitleToastView.label.stringValue
    }

    var testingSwitchTitleToastIsVisible: Bool {
        switchTitleToastView.isHidden == false && switchTitleToastView.alphaValue > 0
    }

    var testingWordmarkIsVisible: Bool { !blankPage.wordmark.isHiddenOrHasHiddenAncestor }

    var testingEmptyStateIsVisible: Bool {
        emptyStateContainer.isHidden == false
    }

    var testingEmptyStateError: String? {
        emptyStateErrorLabel.isHidden ? nil : emptyStateErrorLabel.stringValue
    }

    var testingPDFViewIsHidden: Bool {
        pdfView.isHidden
    }

    var testingOverviewRetainsDocument: Bool {
        overviewGridView.testingHasDocument
    }

    var testingLocalEventMonitoringIsInstalled: Bool {
        leftMouseDownMonitor != nil
            && leftMouseUpMonitor != nil
            && panLockScrollMonitor != nil
            && magnificationMonitor != nil
    }

    func testingBeginUserMagnification() {
        beginUserMagnification()
    }

    func testingRewriteMagnificationEvent(_ event: NSEvent) -> NSEvent? {
        rewriteMagnificationEvent(event)
    }

    var testingReadingFocusIsEnabled: Bool {
        pdfContainerView.readingFocusOverlay.isFocusEnabled
    }

    var testingReadingFocusModeIsEnabled: Bool {
        isReadingFocusModeEnabled
    }

    var testingHorizontalPanLockIsEnabled: Bool {
        isHorizontalPanLocked
    }

    var testingPanLockIndicatorIsVisible: Bool {
        !pdfContainerView.panLockIndicator.isHiddenOrHasHiddenAncestor
    }

    @discardableResult
    func testingHandleContinuousBookScroll(
        deltaX: CGFloat,
        deltaY: CGFloat = 0,
        hasPreciseScrollingDeltas: Bool = true,
        hasScrollPhase: Bool = true,
        isMomentum: Bool = false,
        timestamp: TimeInterval
    ) -> Bool {
        handleBookScroll(
            deltaX: deltaX,
            deltaY: deltaY,
            hasPreciseScrollingDeltas: hasPreciseScrollingDeltas,
            hasScrollPhase: hasScrollPhase,
            isMomentum: isMomentum,
            timestamp: timestamp
        )
    }

    func testingInterruptContinuousBookScrollInput() {
        resetBookPageTurnInput()
    }

    func testingResetBookScrollGesture() {
        resetBookPageTurnState()
    }

    func testingHandleVerticalPageScroll(_ event: NSEvent, pointerIsOverPDF: Bool = true) -> Bool {
        handleVerticalPageScroll(event, pointerIsOverPDF: pointerIsOverPDF)
    }

    func testingRewriteScrollEvent(_ event: NSEvent, pointerIsOverPDF: Bool = true) -> NSEvent? {
        rewriteScrollEventIfNeeded(event, pointerIsOverPDF: pointerIsOverPDF)
    }

    func testingRewriteScrollEventAtPointer(_ event: NSEvent) -> NSEvent? {
        rewriteScrollEventIfNeeded(event, pointerIsOverPDF: pointerEventIsOverPDFContent(event))
    }

    func testingPositionBelongsToCurrentSpread(
        positionPageIndex: Int,
        currentPageIndex: Int
    ) -> Bool {
        guard let session = targetSession(), let document = pdfView.document else { return false }
        return positionBelongsToCurrentSpread(
            ReadingPosition(pageIndex: positionPageIndex, point: .zero),
            currentPageIndex: currentPageIndex,
            session: session,
            document: document
        )
    }
}

extension ReaderViewController: FindBarDelegate {
    func findBar(_ view: FindBarView, didSubmitQuery query: String, scope: SearchScope) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = view.searchOptions
        let submittedKey = SubmittedSearchKey(query: trimmed, scope: scope, options: options)
        let currentQuery = documentStore.searchQuery(in: windowID)
        let currentScope = documentStore.searchScope(in: windowID)
        let currentOptions = documentStore.searchOptions(in: windowID)

        if trimmed.isEmpty {
            lastSubmittedSearchKey = nil
            pendingFindNavigationAfterSearch = nil
            if currentQuery.isEmpty == false || currentScope != scope || currentOptions != options {
                documentStore.updateSearch(
                    query: "",
                    scope: scope,
                    options: options,
                    in: windowID
                )
            }
            syncFindBarStatus()
            return
        }

        if lastSubmittedSearchKey == submittedKey,
           currentQuery == trimmed,
           currentScope == scope,
           currentOptions == options {
            let snapshot = documentStore.searchSnapshot(in: windowID)
            if snapshot.isSearching {
                pendingFindNavigationAfterSearch = submittedKey
                syncFindBarStatus()
                return
            }
            if snapshot.totalMatches > 0 {
                pendingFindNavigationAfterSearch = nil
                onFindActionRequested?(.activateNext)
                return
            }
        }

        if trimmed != currentQuery || scope != currentScope || options != currentOptions {
            pendingFindNavigationAfterSearch = nil
            documentStore.updateSearch(
                query: trimmed,
                scope: scope,
                options: options,
                in: windowID
            )
        }

        lastSubmittedSearchKey = submittedKey
        syncFindBarStatus()
    }

    func findBarRequestsSelectNext(_ view: FindBarView) {
        onFindActionRequested?(.selectNext)
    }

    func findBarRequestsSelectPrevious(_ view: FindBarView) {
        onFindActionRequested?(.selectPrevious)
    }

    func findBarRequestsActivateSelection(_ view: FindBarView) {
        onFindActionRequested?(.activateSelected)
    }

    func findBarRequestsNext(_ view: FindBarView) {
        onFindActionRequested?(.activateNext)
    }

    func findBarRequestsPrevious(_ view: FindBarView) {
        onFindActionRequested?(.activatePrevious)
    }

    func findBarRequestsClose(_ view: FindBarView) {
        hideFindBar()
    }
}
