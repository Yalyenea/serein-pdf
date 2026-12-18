import AppKit
import PDFKit

private final class CollapsibleContainerView: SidebarMaterialView {
    override var fittingSize: NSSize {
        NSSize(width: 1, height: super.fittingSize.height)
    }
}

/// Captures the reader origin before PDFKit handles a Pages-sidebar click.
/// PDFThumbnailView otherwise changes the PDFView directly, leaving no reliable
/// way to distinguish the click from ordinary scrolling after the fact.
final class NavigationTrackingPDFThumbnailView: PDFThumbnailView {
    var onWillNavigate: (() -> Void)?
    var onDidNavigate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        notifyWillNavigate()
        super.mouseDown(with: event)
        notifyDidNavigate()
    }

    func notifyWillNavigate() {
        onWillNavigate?()
    }

    func notifyDidNavigate() {
        onDidNavigate?()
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
    private static let contentInset: CGFloat = 8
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
    var onWillNavigateFromPages: (() -> Void)?
    var onDidNavigateFromPages: (() -> Void)?
    private let thumbnailView = NavigationTrackingPDFThumbnailView()
    private weak var configuredPDFView: PDFView?
    private let modeBar = NSStackView()
    private var modeButtons: [SidebarModeButton] = []
    private var modeBarWidth: NSLayoutConstraint!
    private let modeContentGuide = NSLayoutGuide()
    private var modeHeaderConstraints: [NSLayoutConstraint] = []
    private let emptyStateView = EmptyStateView(
        title: L10n.text("No Document Open", "尚未打开文档"),
        detail: L10n.text("Open a PDF to see its outline and notes.", "打开 PDF 以查看目录和批注。")
    )
    private var lastAppliedDocumentPresence: Bool?
    private var lastAppliedThumbnailWidth: CGFloat = 0
    private var lastAppliedThumbnailColumns: Int = 1
    private var thumbnailContentWidth: NSLayoutConstraint?
    private var appliedMode: RightSidebarMode?
    private static let thumbnailCellSpacing: CGFloat = 4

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
        thumbnailView.onWillNavigate = { [weak self] in
            self?.onWillNavigateFromPages?()
        }
        thumbnailView.onDidNavigate = { [weak self] in
            self?.onDidNavigateFromPages?()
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

        thumbnailView.thumbnailSize = NSSize(width: 96, height: 128)
        thumbnailView.maximumNumberOfColumns = 1
        thumbnailView.backgroundColor = .clear
        thumbnailView.wantsLayer = true
        thumbnailView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        thumbnailView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // The empty state defaults to visible: an empty window should show it
        // even if no store notification arrived before loadView. Keep whatever
        // applyDocumentPresence already set when it ran earlier.
        emptyStateView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for view in [modeBar, thumbnailView, emptyStateView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        container.addLayoutGuide(modeContentGuide)
        constrainSidebarHeader(in: container)
        NSLayoutConstraint.activate([
            modeContentGuide.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            modeContentGuide.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            modeContentGuide.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        // M12-014: the no-document state centers its copy instead of leaving a
        // titlebar-anchored dead zone.
        NSLayoutConstraint.activate([
            emptyStateView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            emptyStateView.leadingAnchor.constraint(
                equalTo: container.leadingAnchor, constant: 16),
            emptyStateView.trailingAnchor.constraint(
                equalTo: container.trailingAnchor, constant: -16),
        ])

        addModeView(outlineViewController.view, in: container)
        addModeView(searchResultsViewController.view, in: container)

        let widthConstraint = thumbnailView.widthAnchor.constraint(equalToConstant: 96)
        widthConstraint.priority = .defaultHigh
        thumbnailContentWidth = widthConstraint

        NSLayoutConstraint.activate([
            thumbnailView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            thumbnailView.leadingAnchor.constraint(
                greaterThanOrEqualTo: container.leadingAnchor, constant: Self.contentInset),
            thumbnailView.trailingAnchor.constraint(
                lessThanOrEqualTo: container.trailingAnchor, constant: -Self.contentInset),
            thumbnailView.topAnchor.constraint(equalTo: modeContentGuide.topAnchor),
            thumbnailView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            widthConstraint,
        ])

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

    // Only entering or leaving fullscreen changes where the tools live.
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
        if change.intersection([.content, .tabs, .rightSidebarMode, .sidebarVisibility, .appearance]).isEmpty == false {
            applyStateFromStore()
        }
        if change.intersection([.content, .tabs, .search]).isEmpty == false {
            let summary = searchResultsViewController.selectionSummary()
            onSearchSelectionDidChange?(summary.selectedIndex, summary.totalMatches)
        }
    }

    /// M12-011: without a PDF document (no active session, or a blank tab) the
    /// mode buttons and mode panes are noise — hide them and show one shared
    /// centered empty state instead. Mode machinery stays intact underneath so
    /// pane lazy-loading and mode memory survive the transition.
    private func applyDocumentPresence() {
        let hasDocument = activeDocument() != nil
        guard hasDocument != lastAppliedDocumentPresence else { return }
        lastAppliedDocumentPresence = hasDocument

        modeBar.isHidden = !hasDocument
        emptyStateView.isHidden = hasDocument
        setModeContentHidden(!hasDocument)
        view.needsLayout = true
    }

    private func setModeContentHidden(_ hidden: Bool) {
        outlineViewController.view.isHidden = hidden || appliedMode != .outline
        thumbnailView.isHidden = hidden || appliedMode != .pages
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

        if mode == .annotations, annotationsViewController.view.superview !== view {
            addModeView(annotationsViewController.view, in: view)
        }
        appliedMode = mode
        setModeContentHidden(emptyStateView.isHidden == false)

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
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            (view as? SidebarMaterialView)?.applySurface()
        }
        modeButtons.forEach { $0.refreshChromeColors() }
        emptyStateView.refreshChromeColors()
        outlineViewController.refreshChromeColors()
        searchResultsViewController.refreshChromeColors()
        if annotationsViewController.isViewLoaded {
            annotationsViewController.refreshChromeColors()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard thumbnailView.pdfView != nil else { return }
        adjustThumbnailSizeForWidth()
    }

    private func updateThumbnailBinding() {
        guard isViewLoaded else { return }
        let sidebarVisible = documentStore.isRightSidebarVisible(in: windowID)
        let showsPages = sidebarVisible && appliedMode == .pages && activeDocument() != nil
        let pdfView = showsPages ? configuredPDFView : nil
        guard thumbnailView.pdfView !== pdfView else { return }
        if pdfView != nil {
            adjustThumbnailSizeForWidth()
        }
        // PDFThumbnailView observes and rasterizes its PDFView even while hidden.
        // Keep the reader weakly until the Pages pane is actually visible.
        thumbnailView.pdfView = pdfView
    }

    private func adjustThumbnailSizeForWidth() {
        let available = max(view.bounds.width - Self.contentInset * 2, 32)
        let visibleHeight = max(view.bounds.height - 56, 240)
        let rowSpacing: CGFloat = 6
        let maxRowHeight = max(visibleHeight / 5 - rowSpacing, 70)
        let widthFromHeight = maxRowHeight / 1.414

        let columns: Int
        if available >= 260 {
            columns = 3
        } else if available >= 160 {
            columns = 2
        } else {
            columns = 1
        }
        let spacing = Self.thumbnailCellSpacing
        let columnWidth = (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        // PDFKit can wrap the last column when the cell pitch is fractional.
        let targetWidth = floor(max(40, min(columnWidth, widthFromHeight, 150)))
        let contentWidth = CGFloat(columns) * targetWidth + CGFloat(max(columns - 1, 0)) * spacing

        thumbnailContentWidth?.constant = contentWidth

        guard abs(targetWidth - lastAppliedThumbnailWidth) > 0.5
            || columns != lastAppliedThumbnailColumns else { return }
        lastAppliedThumbnailWidth = targetWidth
        lastAppliedThumbnailColumns = columns
        thumbnailView.maximumNumberOfColumns = columns
        thumbnailView.thumbnailSize = NSSize(width: targetWidth, height: (targetWidth * 1.414).rounded())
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
    var testingEmptyStateVisible: Bool {
        emptyStateView.isHidden == false
    }

    var testingModeBarHidden: Bool {
        modeBar.isHidden
    }
}
#endif
