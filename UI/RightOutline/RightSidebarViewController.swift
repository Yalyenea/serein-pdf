import AppKit
import PDFKit

private final class CollapsibleContainerView: SidebarMaterialView {
    override var fittingSize: NSSize {
        NSSize(width: 1, height: super.fittingSize.height)
    }
}

extension RightSidebarMode {
    var symbol: String {
        switch self {
        case .outline: "list.bullet"
        case .pages: "square.grid.2x2"
        case .search: "magnifyingglass"
        case .annotations: "text.bubble"
        }
    }

    var label: String {
        switch self {
        case .outline: L10n.text("Outline", "目录")
        case .pages: L10n.text("Pages", "页面")
        case .search: L10n.text("Search", "搜索")
        case .annotations: L10n.text("Annotations", "批注")
        }
    }
}

final class SidebarModeButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { .init() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    func refreshChromeColors() {
        contentTintColor = state == .on ? NightModeStyle.primaryTextColor : NightModeStyle.secondaryTextColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NightModeStyle.primaryTextColor.withAlphaComponent(0.1).setFill()
            let inset = max(2, (bounds.width - 30) / 2)
            NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: 2), xRadius: 7, yRadius: 7).fill()
        }
        super.draw(dirtyRect)
    }
}

final class RightSidebarViewController: NSViewController {
    let documentStore: DocumentStore
    let windowID: UUID
    let outlineViewController: OutlineViewController
    let searchResultsViewController: SearchResultsViewController
    let annotationsViewController: AnnotationsViewController
    var onActivateSearchMatch: ((SearchSidebarMatch) -> Void)?
    var onSearchSelectionDidChange: ((Int?, Int) -> Void)?
    var onActivateAnnotation: ((DocumentHighlightGroup) -> Void)?
    var onDeleteAnnotation: ((DocumentHighlightGroup) -> Void)?
    var onChangeAnnotationColor: ((DocumentHighlightGroup, HighlightColor) -> Void)?
    let pagesGrid = OverviewGridView(placement: .sidebar)
    private weak var configuredPDFView: PDFView?
    private(set) weak var pagesPDFView: PDFView?
    var isShowingOverview = false {
        didSet { updateThumbnailBinding() }
    }
    private let modeBar = NSStackView()
    private var modeButtons: [SidebarModeButton] = []
    private var modeBarWidth: NSLayoutConstraint!
    private let modeContentGuide = NSLayoutGuide()
    private var modeHeaderConstraints: [NSLayoutConstraint] = []
    private var lastAppliedDocumentPresence: Bool?
    private var appliedMode: RightSidebarMode?
    private var pageScrollBeforeSearch: (sessionID: UUID, origin: NSPoint)?

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        self.outlineViewController = OutlineViewController(documentStore: documentStore, windowID: windowID)
        self.searchResultsViewController = SearchResultsViewController(documentStore: documentStore, windowID: windowID)
        self.annotationsViewController = AnnotationsViewController(documentStore: documentStore, windowID: windowID)
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Outline", "目录")
        addChild(outlineViewController)
        addChild(searchResultsViewController)
        addChild(annotationsViewController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(pdfView: PDFView) {
        outlineViewController.bind(to: pdfView)
        configuredPDFView = pdfView
        updateThumbnailBinding()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        searchResultsViewController.onActivateMatch = { [weak self] match in
            self?.onActivateSearchMatch?(match)
        }
        searchResultsViewController.onSelectionChanged = { [weak self] selectedIndex, total in
            self?.onSearchSelectionDidChange?(selectedIndex, total)
        }
        annotationsViewController.onActivateHighlight = { [weak self] group in
            self?.onActivateAnnotation?(group)
        }
        annotationsViewController.onDeleteHighlight = { [weak self] group in
            self?.onDeleteAnnotation?(group)
        }
        annotationsViewController.onChangeHighlightColor = { [weak self] group, color in
            self?.onChangeAnnotationColor?(group, color)
        }
        applyMode()
        applyDocumentPresence()
        updateThumbnailBinding()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let container = CollapsibleContainerView()
        container.applySurface()
        container.layer?.masksToBounds = true

        modeBar.identifier = NSUserInterfaceItemIdentifier("rightSidebarModes")
        modeBar.orientation = .horizontal
        modeBar.distribution = .fillEqually
        modeBar.spacing = 0
        modeBarWidth = modeBar.widthAnchor.constraint(equalToConstant: 112)
        modeBarWidth.isActive = true
        for mode in RightSidebarMode.allCases {
            let button = SidebarModeButton(title: "", target: self, action: #selector(modeChanged(_:)))
            button.tag = mode.rawValue
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.imagePosition = .imageOnly
            button.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.label)
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            button.toolTip = mode.label
            button.setAccessibilityLabel(mode.label)
            button.setAccessibilityRole(.radioButton)
            button.heightAnchor.constraint(equalToConstant: TabChrome.toolbarButtonSize).isActive = true
            modeBar.addArrangedSubview(button)
            modeButtons.append(button)
        }

        modeBar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(modeBar)

        container.addLayoutGuide(modeContentGuide)
        constrainSidebarHeader(in: container)
        NSLayoutConstraint.activate([
            modeContentGuide.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            modeContentGuide.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            modeContentGuide.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        addModeView(outlineViewController.view, in: container)
        addModeView(searchResultsViewController.view, in: container)
        addModeView(pagesGrid, in: container)

        view = container
    }

    private func addModeView(_ content: NSView, in container: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        let constraints = [
            content.leadingAnchor.constraint(equalTo: modeContentGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: modeContentGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: modeContentGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: modeContentGuide.bottomAnchor),
        ]
        constraints.forEach { $0.priority = .defaultHigh }
        NSLayoutConstraint.activate(constraints)
    }

    func setHeaderHost(_ titlebar: NSView?) {
        let sidebar = view
        let host = titlebar ?? sidebar
        guard modeBar.superview !== host else { return }
        NSLayoutConstraint.deactivate(modeHeaderConstraints)
        modeBar.removeFromSuperview()
        host.addSubview(modeBar, positioned: .above, relativeTo: nil)
        if let titlebar {
            modeHeaderConstraints = [
                modeBar.leadingAnchor.constraint(equalTo: titlebar.leadingAnchor),
                modeBar.centerYAnchor.constraint(equalTo: titlebar.centerYAnchor),
                modeContentGuide.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor,
                                                       constant: TabChrome.headerSpacing),
            ]
            NSLayoutConstraint.activate(modeHeaderConstraints)
        } else {
            constrainSidebarHeader(in: sidebar)
        }
    }

    func setHeaderWidth(_ width: CGFloat) {
        if modeBarWidth.constant != width { modeBarWidth.constant = width }
    }

    private func constrainSidebarHeader(in sidebar: NSView) {
        modeHeaderConstraints = [
            modeBar.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            modeBar.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor),
            modeContentGuide.topAnchor.constraint(equalTo: modeBar.bottomAnchor),
        ]
        NSLayoutConstraint.activate(modeHeaderConstraints)
    }

    @objc
    private func modeChanged(_ sender: SidebarModeButton) {
        guard let mode = RightSidebarMode(rawValue: sender.tag) else { return }
        sender.state = .on
        setMode(mode)
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        // Outline/search/annotations controllers observe the store themselves for content.
        guard notification.isOnlyReadingPositionChange == false else { return }
        let change = notification.documentStoreChange
        if change.containsOnly(.annotations), pagesPDFView != nil, let id = activeDocument()?.id,
           notification.affects(sessionID: id) {
            pagesGrid.reloadPageImages(notification.annotationPages)
        }
        if change.intersection([.content, .tabs, .rightSidebarMode, .sidebarVisibility, .appearance]).isEmpty == false {
            applyStateFromStore()
        }
        if change.intersection([.content, .tabs, .search]).isEmpty == false {
            let summary = searchResultsViewController.selectionSummary()
            onSearchSelectionDidChange?(summary.selectedIndex, summary.totalMatches)
        }
    }

    private func applyDocumentPresence() {
        let hasDocument = activeDocument() != nil
        guard hasDocument != lastAppliedDocumentPresence else { return }
        lastAppliedDocumentPresence = hasDocument

        modeBar.isHidden = !hasDocument
        setModeContentHidden(!hasDocument)
        view.needsLayout = true
    }

    private func setModeContentHidden(_ hidden: Bool) {
        outlineViewController.view.isHidden = hidden || appliedMode != .outline
        pagesGrid.isHidden = hidden || appliedMode != .pages
        searchResultsViewController.view.isHidden = hidden || appliedMode != .search
        if annotationsViewController.isViewLoaded {
            annotationsViewController.view.isHidden = hidden || appliedMode != .annotations
        }
    }

    private func activeDocument() -> DocumentSession? {
        guard let session = documentStore.activeSession(in: windowID) else { return nil }
        return session.isBlank ? nil : session
    }

    private func applyMode() {
        let mode = documentStore.rightSidebarMode(in: windowID)
        guard appliedMode != mode else { return }
        for button in modeButtons {
            button.state = button.tag == mode.rawValue ? .on : .off
            button.refreshChromeColors()
        }

        if appliedMode == .pages, mode == .search, let id = activeDocument()?.id, pagesPDFView != nil {
            pageScrollBeforeSearch = (id, pagesGrid.scrollOrigin)
        } else if mode != .pages {
            pageScrollBeforeSearch = nil
        }

        if mode == .annotations, annotationsViewController.view.superview !== view {
            addModeView(annotationsViewController.view, in: view)
        }
        appliedMode = mode
        setModeContentHidden(lastAppliedDocumentPresence != true)

        view.needsLayout = true
    }

    func refreshLanguage() {
        title = L10n.text("Outline", "目录")
        for (button, mode) in zip(modeButtons, RightSidebarMode.allCases) {
            button.toolTip = mode.label
            button.setAccessibilityLabel(mode.label)
        }
        outlineViewController.title = title
        searchResultsViewController.title = RightSidebarMode.search.label
        annotationsViewController.title = RightSidebarMode.annotations.label
        annotationsViewController.refreshLanguage()
        pagesGrid.refreshTheme()
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            (view as? SidebarMaterialView)?.applySurface()
        }
        modeButtons.forEach { $0.refreshChromeColors() }
        pagesGrid.refreshTheme()
        outlineViewController.refreshChromeColors()
        searchResultsViewController.refreshChromeColors()
        if annotationsViewController.isViewLoaded {
            annotationsViewController.refreshChromeColors()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        adjustThumbnailSizeForWidth()
    }

    private func updateThumbnailBinding() {
        guard isViewLoaded else { return }
        let sidebarVisible = !isShowingOverview && documentStore.isRightSidebarVisible(in: windowID)
        let showsPages = sidebarVisible && appliedMode == .pages && activeDocument() != nil
        let pdfView = showsPages ? configuredPDFView : nil
        guard pagesPDFView !== pdfView else {
            // In-place page edits detach the grid without replacing the PDFView.
            if pagesGrid.document !== pdfView?.document { syncPagesDocument() }
            return
        }
        let center = NotificationCenter.default
        center.removeObserver(self, name: .PDFViewDocumentChanged, object: pagesPDFView)
        center.removeObserver(self, name: .PDFViewPageChanged, object: pagesPDFView)
        pagesPDFView = pdfView
        guard let pdfView else {
            pagesGrid.releaseDocument()
            return
        }
        center.addObserver(self, selector: #selector(syncPagesDocument), name: .PDFViewDocumentChanged, object: pdfView)
        center.addObserver(self, selector: #selector(syncPagesCurrentPage), name: .PDFViewPageChanged, object: pdfView)
        syncPagesDocument()
    }

    @objc private func syncPagesDocument() {
        guard let document = pagesPDFView?.document else {
            pagesGrid.releaseDocument()
            return
        }
        adjustThumbnailSizeForWidth()
        pagesGrid.configure(document: document, currentPage: pagesPDFView?.currentPage.map(document.index(for:)) ?? 0)
        syncPagesCurrentPage()
        if let saved = pageScrollBeforeSearch {
            pageScrollBeforeSearch = nil
            if saved.sessionID == activeDocument()?.id { pagesGrid.scrollOrigin = saved.origin }
        }
    }

    @objc private func syncPagesCurrentPage() {
        guard let document = pagesPDFView?.document, let page = pagesPDFView?.currentPage else { return }
        pagesGrid.followPage(document.index(for: page))
    }

    private func adjustThumbnailSizeForWidth() {
        guard let page = pagesPDFView?.document?.page(at: 0), view.bounds.width > 1 else { return }
        let bounds = page.displayedCropBox
        guard bounds.width > 0, bounds.height > 0 else { return }
        let minimumPageWidth: CGFloat = 76
        let inset: CGFloat = 10
        let spacing: CGFloat = 10
        let available = view.bounds.width - 2 * inset
        let columns = min(3, max(1, Int((available + spacing) / (minimumPageWidth + spacing))))
        let width = max(1, floor((available - CGFloat(columns - 1) * spacing) / CGFloat(columns)))
        let height = (width * bounds.height / bounds.width).rounded()
        let size = NSSize(width: width, height: height + OverviewGridLayout.captionHeight)
        guard pagesGrid.columns != columns || pagesGrid.cellSize != size else { return }
        pagesGrid.applyLayout(columns: columns, cellSize: size, spacing: spacing, edgeInset: inset)
    }

    func toggleMode() {
        documentStore.toggleRightSidebarMode(in: windowID)
    }

    func setMode(_ newMode: RightSidebarMode) {
        documentStore.setRightSidebarMode(newMode, in: windowID)
    }

    var selectedAnnotationGroupID: String? {
        annotationsViewController.isViewLoaded ? annotationsViewController.selectedGroupID : nil
    }

    func applyStateFromStore() {
        applyMode()
        applyDocumentPresence()
        updateThumbnailBinding()
    }

    func selectNextSearchMatch(activate: Bool) -> SearchSidebarMatch? {
        let match = searchResultsViewController.selectNextMatch()
        if activate, let selected = match {
            onActivateSearchMatch?(selected)
        }
        return match
    }

    func selectPreviousSearchMatch(activate: Bool) -> SearchSidebarMatch? {
        let match = searchResultsViewController.selectPreviousMatch()
        if activate, let selected = match {
            onActivateSearchMatch?(selected)
        }
        return match
    }

    func activateSelectedSearchMatch() -> SearchSidebarMatch? {
        searchResultsViewController.activateSelectedMatch()
    }
}

#if DEBUG
extension RightSidebarViewController {
    var testingModeBarHidden: Bool {
        modeBar.isHidden
    }
}
#endif
