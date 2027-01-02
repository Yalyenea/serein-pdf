import AppKit
import PDFKit

struct OutlineSourceFingerprint: Equatable {
    struct Session: Equatable {
        let id: UUID
        let title: String
        let fileSnapshot: PDFFileSnapshot?
        let isOutlineLoaded: Bool
    }

    let isContinuousReading: Bool
    let sessions: [Session]

    @MainActor
    static func capture(from documentStore: DocumentStore, windowID: UUID) -> OutlineSourceFingerprint {
        let isContinuousReading = documentStore.isContinuousReadingEnabled(in: windowID)
        let sessionIDs: [UUID]
        if isContinuousReading {
            sessionIDs = documentStore.continuousReadingSessionIDs(in: windowID)
        } else {
            sessionIDs = documentStore.activeSessionID(in: windowID).map { [$0] } ?? []
        }
        return OutlineSourceFingerprint(
            isContinuousReading: isContinuousReading,
            sessions: sessionIDs.compactMap { sessionID in
                documentStore.session(for: sessionID).map {
                    Session(
                        id: $0.id,
                        title: $0.title,
                        fileSnapshot: $0.fileSnapshot,
                        isOutlineLoaded: $0.isOutlineLoaded
                    )
                }
            }
        )
    }
}

private final class OutlineClipView: NSClipView {
    weak var outline: OutlineViewController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        bounds.origin.x = 0
        if let documentView {
            let maximumY = max(documentView.frame.height - bounds.height, 0)
            bounds.origin.y = min(max(bounds.origin.y, 0), maximumY)
        }
        return bounds
    }

    override func scroll(to newOrigin: NSPoint) {
        super.scroll(to: clampedOrigin(for: newOrigin))
        outline?.mountVisibleRows()
    }

    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        super.setBoundsOrigin(clampedOrigin(for: newOrigin))
        outline?.mountVisibleRows()
    }

    private func clampedOrigin(for origin: NSPoint) -> NSPoint {
        guard let documentView else {
            return NSPoint(x: 0, y: max(origin.y, 0))
        }
        let maximumY = max(documentView.frame.height - bounds.height, 0)
        return NSPoint(x: 0, y: min(max(origin.y, 0), maximumY))
    }
}

private final class OutlineScrollView: NSScrollView {
    let clip = OutlineClipView()

    override func scrollWheel(with event: NSEvent) {
        clip.outline?.isFollowingSuspended = true
        let isHorizontalOnly = abs(event.scrollingDeltaX) > 0.1 && abs(event.scrollingDeltaY) < 0.1
        guard isHorizontalOnly == false else {
            lockHorizontalPosition()
            return
        }

        super.scrollWheel(with: event)
        lockHorizontalPosition()
    }

    func lockHorizontalPosition() {
        let currentBounds = contentView.bounds
        guard currentBounds.origin.x != 0 else { return }
        contentView.scroll(to: NSPoint(x: 0, y: currentBounds.origin.y))
        reflectScrolledClipView(contentView)
    }
}

private final class OutlineInteractionView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var onCommand: ((Selector) -> Bool)?
    private var hoverTrackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        onFocusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        onFocusChanged?(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    override func doCommand(by selector: Selector) {
        if onCommand?(selector) != true { super.doCommand(by: selector) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChanged?(false) }
}

private final class OutlineDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class OutlineRowsContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class OutlineRowTextField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        if let rowView = enclosingOutlineRowView {
            rowView.mouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    private var enclosingOutlineRowView: OutlineRowView? {
        var next: NSView? = superview
        while let view = next {
            if let rowView = view as? OutlineRowView {
                return rowView
            }
            next = view.superview
        }
        return nil
    }
}

final class OutlineRowView: NSControl {
    static let rowIdentifierPrefix = "outlineRow"

    fileprivate static let minimumHeight: CGFloat = 22
    fileprivate static let horizontalPadding: CGFloat = 6
    fileprivate static let verticalPadding: CGFloat = 3
    fileprivate static let indentationPerLevel: CGFloat = 13
    fileprivate static let disclosureSize: CGFloat = 14
    fileprivate static let disclosureTextSpacing: CGFloat = 3

    let node: OutlineNode
    let path: [Int]
    let textField: NSTextField = OutlineRowTextField(labelWithString: "")
    private let level: Int
    private let disclosureButton = NSButton()
    private let onActivate: (OutlineNode) -> Void
    private let onToggleExpansion: () -> Void
    private let isExpandable: Bool
    private var isRowSelected: Bool
    private var isRowExpanded: Bool

    init(
        node: OutlineNode,
        path: [Int],
        level: Int,
        attributedTitle: NSAttributedString,
        isExpandable: Bool,
        isExpanded: Bool,
        isSelected: Bool,
        onActivate: @escaping (OutlineNode) -> Void,
        onToggleExpansion: @escaping () -> Void
    ) {
        self.node = node
        self.path = path
        self.level = level
        self.onActivate = onActivate
        self.onToggleExpansion = onToggleExpansion
        self.isExpandable = isExpandable
        self.isRowSelected = isSelected
        self.isRowExpanded = isExpanded
        super.init(frame: .zero)

        identifier = NSUserInterfaceItemIdentifier(Self.identifier(for: path))
        wantsLayer = true
        layer?.cornerRadius = 5
        setAccessibilityElement(true)
        setAccessibilityLabel(node.title)
        setAccessibilityRole(.button)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        disclosureButton.identifier = NSUserInterfaceItemIdentifier("outlineDisclosureButton-\(Self.pathKey(path))")
        disclosureButton.isBordered = false
        disclosureButton.bezelStyle = .regularSquare
        disclosureButton.imagePosition = .imageOnly
        disclosureButton.controlSize = .mini
        disclosureButton.focusRingType = .none
        disclosureButton.target = self
        disclosureButton.action = #selector(toggleExpansion(_:))
        disclosureButton.setButtonType(.momentaryChange)
        disclosureButton.isEnabled = isExpandable
        disclosureButton.alphaValue = isExpandable ? 1 : 0
        updateDisclosureAppearance()
        disclosureButton.contentTintColor = NightModeStyle.tertiaryTextColor

        textField.maximumNumberOfLines = 0
        textField.lineBreakMode = .byCharWrapping
        textField.drawsBackground = false
        textField.backgroundColor = .clear
        textField.isBordered = false
        textField.isEditable = false
        textField.isSelectable = false
        textField.cell?.wraps = true
        textField.cell?.isScrollable = false
        textField.cell?.usesSingleLineMode = false
        textField.cell?.lineBreakMode = .byCharWrapping
        textField.cell?.truncatesLastVisibleLine = false
        textField.attributedStringValue = attributedTitle
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.required, for: .vertical)

        for view in [disclosureButton, textField] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        let leading = Self.horizontalPadding + CGFloat(level) * Self.indentationPerLevel
        // The row can be narrower than its indentation before the sidebar opens.
        let trailing = textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalPadding)
        trailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            disclosureButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            disclosureButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            disclosureButton.widthAnchor.constraint(equalToConstant: Self.disclosureSize),
            disclosureButton.heightAnchor.constraint(equalToConstant: Self.disclosureSize),

            textField.leadingAnchor.constraint(
                equalTo: disclosureButton.trailingAnchor,
                constant: Self.disclosureTextSpacing
            ),
            trailing,
            textField.topAnchor.constraint(equalTo: topAnchor, constant: Self.verticalPadding),
            textField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.verticalPadding),

            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight),
        ])

        updateSelectionAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func identifier(for path: [Int]) -> String {
        "\(rowIdentifierPrefix)-\(pathKey(path))"
    }

    static func pathKey(_ path: [Int]) -> String {
        path.map(String.init).joined(separator: "-")
    }

    static func fittingHeight(for attributedTitle: NSAttributedString, level: Int, rowWidth: CGFloat) -> CGFloat {
        let textWidth = textWidth(for: rowWidth, level: level)
        let boundingRect = attributedTitle.boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return max(minimumHeight, ceil(boundingRect.height) + verticalPadding * 2)
    }

    static func textWidth(for rowWidth: CGFloat, level: Int) -> CGFloat {
        max(
            rowWidth -
                horizontalPadding * 2 -
                CGFloat(level) * indentationPerLevel -
                disclosureSize -
                disclosureTextSpacing,
            1
        )
    }

    func updateAppearance(attributedTitle: NSAttributedString, isExpanded: Bool, isSelected: Bool) {
        textField.attributedStringValue = attributedTitle
        isRowExpanded = isExpanded
        updateDisclosureAppearance()
        isRowSelected = isSelected
        refreshChromeColors()
    }

    func applyManualFrame(_ frame: NSRect) {
        self.frame = frame
        textField.preferredMaxLayoutWidth = Self.textWidth(for: frame.width, level: level)
        needsLayout = true
    }

    func performPrimaryAction() {
        activate()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        activate()
    }

    override func layout() {
        super.layout()
        textField.preferredMaxLayoutWidth = Self.textWidth(for: bounds.width, level: level)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    private func activate() {
        onActivate(node)
    }

    @objc
    private func toggleExpansion(_ sender: NSButton) {
        onToggleExpansion()
    }

    private func updateSelectionAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isRowSelected
                ? NightModeStyle.selectedChromeBackgroundColor.cgColor
                : NSColor.clear.cgColor
        }
    }

    private func refreshChromeColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disclosureButton.contentTintColor = NightModeStyle.tertiaryTextColor
        }
        updateSelectionAppearance()
    }

    private func updateDisclosureAppearance() {
        guard isExpandable else {
            disclosureButton.image = nil
            disclosureButton.toolTip = nil
            return
        }

        let accessibilityDescription = isRowExpanded ? L10n.text("Collapse section", "收起章节") : L10n.text("Expand section", "展开章节")
        disclosureButton.image = NSImage(
            systemSymbolName: isRowExpanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: accessibilityDescription
        )
        disclosureButton.toolTip = accessibilityDescription
    }
}

final class OutlineViewController: NSViewController, NSSearchFieldDelegate {
    private struct VisibleRow {
        let node: OutlineNode
        let path: [Int]
        let level: Int
        var frame = NSRect.zero
    }

    private static let outlineFontSize: CGFloat = 13
    private static let wrappedLineHeight: CGFloat = 14
    private static let rowSpacing: CGFloat = 1
    private static let filterHeight: CGFloat = 28
    private static let filterToBodySpacing: CGFloat = 8
    private static let headerTopInset: CGFloat = 11

    let documentStore: DocumentStore
    let windowID: UUID
    var onNavigationRequested: ((OutlineNavigationRequest) -> Void)?
    var onQuickNavigationEnded: (() -> Void)?
    var preferredContentHeightDidChange: (() -> Void)?
    var navigationFocusDidChange: ((Bool) -> Void)?
    private let headerButton: NSButton?
    private let expansionToggleButton = NSButton()
    private let filterField = NSSearchField()
    private let filterCell = ThemedSearchFieldCell(textCell: "")
    private let emptyStateLabel = NSTextField(labelWithString: "")
    private let scrollView = OutlineScrollView()
    private let outlineDocumentView = OutlineDocumentView()
    private let rowsContainerView = OutlineRowsContainerView()
    private var nodes: [OutlineNode] = []
    private var locationResolver = OutlineLocationResolver(nodes: [])
    private var displayedReadingLocation: OutlineReadingLocation?
    private var displayedViewport: (size: NSSize, scale: CGFloat)?
    private var liveReadingLocation: OutlineReadingLocation?
    private weak var observedPDFView: PDFView?
    private var activePath: [Int]?
    private var isPointerInside = false
    fileprivate var isFollowingSuspended = false
    private var isFilterFieldFocused = false
    private var isQuickNavigationActive = false
    private var filterQuery = ""
    private var displayedSourceFingerprint: OutlineSourceFingerprint?
    private(set) var outlineReloadCount = 0
    private var collapsedPaths = Set<[Int]>()
    private var expandablePaths = Set<[Int]>()
    private var selectedPath: [Int]?
    private var rowViewCache: [[Int]: OutlineRowView] = [:]
    private var renderedRows: [VisibleRow] = []
    private var mountedRange: Range<Int>?
    private var pendingScrollAnchor: (path: [Int], offset: CGFloat)?

    init(documentStore: DocumentStore, windowID: UUID, headerButton: NSButton? = nil) {
        self.documentStore = documentStore
        self.windowID = windowID
        self.headerButton = headerButton
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Outline", "目录")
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
        reloadOutline()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if outlineDocumentView.frame.width != rowWidth { layoutOutlineRows() }
        mountVisibleRows()
        if let anchor = pendingScrollAnchor, !view.isHiddenOrHasHiddenAncestor {
            pendingScrollAnchor = nil
            if let row = renderedRows.first(where: { $0.path == anchor.path }) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: row.frame.minY + min(anchor.offset, row.frame.height)))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }
        if isFollowingSuspended == false, isQuickNavigationActive == false, filterQuery.isEmpty {
            revealSelectedRow()
        }
    }

    // Rewrapped headings have different heights in the sidebar and the floating panel.
    private var scrollAnchor: (path: [Int], offset: CGFloat)? {
        if let pendingScrollAnchor { return pendingScrollAnchor }
        let y = scrollView.contentView.bounds.minY
        for row in renderedRows {
            if row.frame.maxY > y { return (row.path, y - row.frame.minY) }
        }
        return nil
    }

    func preserveScrollAnchor() {
        pendingScrollAnchor = scrollAnchor
    }

    func adoptBrowsingState(from source: OutlineViewController) {
        guard source.isViewLoaded else { return }
        loadViewIfNeeded()
        guard displayedSourceFingerprint == source.displayedSourceFingerprint else { return }
        pendingScrollAnchor = source.scrollAnchor
        isFollowingSuspended = source.isFollowingSuspended
        selectedPath = source.selectedPath
        collapsedPaths = source.collapsedPaths
        filterField.stringValue = source.filterField.stringValue
        if filterQuery != source.filterQuery {
            filterQuery = source.filterQuery
            rowViewCache.removeAll()
            rowsContainerView.subviews.forEach { $0.removeFromSuperview() }
        }
        renderOutlineRows()
        view.needsLayout = true
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func bind(to pdfView: PDFView?) {
        guard observedPDFView !== pdfView else { return }
        if let observedPDFView {
            NotificationCenter.default.removeObserver(self, name: .readerViewportDidChange, object: observedPDFView)
        }
        observedPDFView = pdfView
        liveReadingLocation = nil
        if let pdfView {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleReaderViewportDidChange(_:)),
                name: .readerViewportDidChange,
                object: pdfView
            )
        }
        if isViewLoaded { refreshCurrentLocation(force: true) }
    }

    @objc
    private func handleReaderViewportDidChange(_ notification: Notification) {
        guard let location = OutlineReadingLocation.fromViewportNotification(
            notification, documentStore: documentStore, windowID: windowID
        ) else { return }
        liveReadingLocation = location
        if isViewLoaded { refreshCurrentLocation() }
    }

    override func loadView() {
        let container = OutlineInteractionView()
        container.onHoverChanged = { [weak self] isInside in
            self?.isPointerInside = isInside
        }
        container.onFocusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.beginQuickNavigation()
            } else {
                self.refreshNavigationFocusAfterResponderChange()
            }
        }
        container.onCommand = { [weak self] selector in
            self?.handleNavigationCommand(selector) ?? false
        }
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        filterField.cell = filterCell
        filterField.isEditable = true
        filterField.isSelectable = true
        // AppKit reserves the search icon inset for the field editor only with a bezel.
        filterField.isBezeled = true
        filterField.bezelStyle = .squareBezel
        filterField.drawsBackground = false

        expansionToggleButton.identifier = NSUserInterfaceItemIdentifier("outlineExpansionToggleButton")
        expansionToggleButton.imagePosition = .imageOnly
        expansionToggleButton.isBordered = false
        expansionToggleButton.bezelStyle = .regularSquare
        expansionToggleButton.controlSize = .small
        expansionToggleButton.focusRingType = .none
        expansionToggleButton.target = self
        expansionToggleButton.action = #selector(toggleOutlineExpansion(_:))
        expansionToggleButton.setButtonType(.momentaryChange)

        filterField.identifier = NSUserInterfaceItemIdentifier("outlineFilterField")
        filterField.controlSize = .small
        filterField.focusRingType = .none
        filterField.font = .systemFont(ofSize: 13)
        filterField.sendsSearchStringImmediately = true
        filterField.sendsWholeSearchString = false
        filterField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filterField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filterField.delegate = self
        refreshFilterTheme()

        emptyStateLabel.font = .systemFont(ofSize: 12)
        emptyStateLabel.identifier = NSUserInterfaceItemIdentifier("outlineEmptyStateLabel")
        emptyStateLabel.textColor = NightModeStyle.secondaryTextColor
        emptyStateLabel.maximumNumberOfLines = 0
        emptyStateLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        rowsContainerView.identifier = NSUserInterfaceItemIdentifier("outlineRowsStack")
        rowsContainerView.autoresizesSubviews = false
        outlineDocumentView.identifier = NSUserInterfaceItemIdentifier("outlineDocumentView")
        outlineDocumentView.wantsLayer = true
        outlineDocumentView.layer?.backgroundColor = NSColor.clear.cgColor
        outlineDocumentView.addSubview(rowsContainerView)

        scrollView.identifier = NSUserInterfaceItemIdentifier("outlineScrollView")
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .none
        scrollView.clip.outline = self
        scrollView.contentView = scrollView.clip
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.backgroundColor = .clear
        scrollView.documentView = outlineDocumentView

        let contentViews: [NSView] = [expansionToggleButton, filterField, emptyStateLabel, scrollView]
        for view in contentViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }

        if let headerButton {
            headerButton.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(headerButton)
            NSLayoutConstraint.activate([
                headerButton.centerYAnchor.constraint(equalTo: filterField.centerYAnchor),
                headerButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
                headerButton.widthAnchor.constraint(equalToConstant: 24),
                headerButton.heightAnchor.constraint(equalToConstant: 24),
                expansionToggleButton.trailingAnchor.constraint(equalTo: headerButton.leadingAnchor, constant: -4),
            ])
        } else {
            expansionToggleButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14).isActive = true
        }
        NSLayoutConstraint.activate([
            expansionToggleButton.widthAnchor.constraint(equalToConstant: 22),
            expansionToggleButton.heightAnchor.constraint(equalToConstant: 20),

            filterField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            filterField.heightAnchor.constraint(equalToConstant: Self.filterHeight),

            emptyStateLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            emptyStateLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            emptyStateLabel.topAnchor.constraint(equalTo: filterField.bottomAnchor, constant: 12),

            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.topAnchor.constraint(
                equalTo: filterField.bottomAnchor,
                constant: Self.filterToBodySpacing
            ),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            filterField.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.headerTopInset),
            filterField.trailingAnchor.constraint(equalTo: expansionToggleButton.leadingAnchor, constant: -6),
            expansionToggleButton.centerYAnchor.constraint(equalTo: filterField.centerYAnchor),
        ])
        view = container
        updateExpansionToggleButton()
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.clear.cgColor
            outlineDocumentView.layer?.backgroundColor = NSColor.clear.cgColor
            scrollView.contentView.backgroundColor = .clear
            expansionToggleButton.contentTintColor = NightModeStyle.tertiaryTextColor
            headerButton?.contentTintColor = NightModeStyle.secondaryTextColor
            emptyStateLabel.textColor = NightModeStyle.secondaryTextColor
            refreshFilterTheme()
        }
        renderOutlineRows()
    }

    private func refreshFilterTheme() {
        filterField.effectiveAppearance.performAsCurrentDrawingAppearance {
            filterCell.applyTheme(to: filterField, placeholder: L10n.text("Filter headings", "筛选标题"))
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        let nextQuery = filterField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard nextQuery != filterQuery else { return }
        filterQuery = nextQuery
        isFollowingSuspended = true
        rowViewCache.removeAll()
        rowsContainerView.subviews.forEach { $0.removeFromSuperview() }
        renderOutlineRows()
        selectInitialQuickNavigationRow()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        isFilterFieldFocused = true
        beginQuickNavigation()
    }

    private func beginQuickNavigation() {
        isQuickNavigationActive = true
        isFollowingSuspended = true
        selectInitialQuickNavigationRow()
        navigationFocusDidChange?(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        isFilterFieldFocused = false
        isQuickNavigationActive = false
        navigationFocusDidChange?(false)
    }

    private func refreshNavigationFocusAfterResponderChange() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let responder = self.view.window?.firstResponder
            self.isFilterFieldFocused = self.filterField.currentEditor().map { $0 === responder } ?? false
            let focused = responder === self.view || self.isFilterFieldFocused
            self.isQuickNavigationActive = focused
            self.navigationFocusDidChange?(focused)
        }
    }

    @discardableResult
    func focusOutlineForQuickNavigation() -> Bool {
        loadViewIfNeeded()
        guard nodes.isEmpty == false, let window = view.window else { return false }
        guard window.makeFirstResponder(view) else { return false }
        beginQuickNavigation()
        return true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === filterField else { return false }
        return handleNavigationCommand(commandSelector)
    }

    private func handleNavigationCommand(_ commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveQuickNavigationSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            moveQuickNavigationSelection(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            guard let row = renderedRows.first(where: { $0.path == selectedPath }),
                  row.node.destination != nil else { return true }
            activate(node: row.node, at: row.path)
            finishQuickNavigation()
        case #selector(NSResponder.cancelOperation(_:)):
            finishQuickNavigation()
        default:
            return false
        }
        return true
    }

    private var navigableRows: [VisibleRow] {
        renderedRows.filter {
            $0.node.destination != nil
                && (filterQuery.isEmpty || $0.node.title.localizedCaseInsensitiveContains(filterQuery))
        }
    }

    private func selectInitialQuickNavigationRow() {
        guard isQuickNavigationActive else { return }
        let rows = navigableRows
        let nextPath = rows.first(where: { $0.path == selectedPath })?.path ?? rows.first?.path
        setSelectedPath(nextPath)
        revealSelectedRow()
    }

    private func moveQuickNavigationSelection(by delta: Int) {
        let rows = navigableRows
        guard rows.isEmpty == false else { return }
        let currentIndex = rows.firstIndex { $0.path == selectedPath }
        let nextIndex = min(max((currentIndex ?? (delta > 0 ? -1 : rows.count)) + delta, 0), rows.count - 1)
        setSelectedPath(rows[nextIndex].path)
        revealSelectedRow()
    }

    func finishQuickNavigation() {
        isQuickNavigationActive = false
        isFilterFieldFocused = false
        if filterQuery.isEmpty == false {
            filterQuery = ""
            filterField.stringValue = ""
            rowViewCache.removeAll()
            rowsContainerView.subviews.forEach { $0.removeFromSuperview() }
            renderOutlineRows()
        }
        setSelectedPath(activePath)
        view.window?.makeFirstResponder(nil)
        navigationFocusDidChange?(false)
        onQuickNavigationEnded?()
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        guard notification.isOnlySidebarChromeChange == false else { return }
        if notification.isOnlyReadingPositionChange {
            refreshCurrentLocation()
            return
        }
        let change = notification.documentStoreChange
        guard change.intersection([.content, .tabs]).isEmpty == false else { return }
        let sourceFingerprint = OutlineSourceFingerprint.capture(
            from: documentStore,
            windowID: windowID
        )
        if displayedSourceFingerprint != sourceFingerprint {
            reloadOutline()
        }
        refreshCurrentLocation()
    }

    private func reloadOutline() {
        guard isViewLoaded else { return }

        pendingScrollAnchor = nil
        outlineReloadCount += 1
        nodes = documentStore.outlineTreeForSidebar(in: windowID)
        locationResolver = OutlineLocationResolver(nodes: nodes)
        displayedReadingLocation = nil
        displayedSourceFingerprint = OutlineSourceFingerprint.capture(
            from: documentStore,
            windowID: windowID
        )
        expandablePaths = Self.expandablePaths(in: nodes)
        collapsedPaths = collapsedPaths.intersection(expandablePaths)
        selectedPath = nil
        rowViewCache.removeAll()
        renderedRows.removeAll()
        rowsContainerView.subviews.forEach { $0.removeFromSuperview() }
        renderOutlineRows()
        updateExpansionToggleButton()
        refreshCurrentLocation(force: true)
    }

    private func refreshCurrentLocation(force: Bool = false) {
        let storedLocation = OutlineReadingLocation.capture(from: documentStore, windowID: windowID)
        let location = liveReadingLocation?.sessionID == storedLocation?.sessionID
            ? liveReadingLocation ?? storedLocation : storedLocation
        let positionChanged = displayedReadingLocation != location
        guard force || positionChanged else { return }
        // PDFKit can publish the new top of the page after the sidebar animation ends.
        let viewport = observedPDFView.map { (size: $0.bounds.size, scale: $0.scaleFactor) }
        let reflowed = displayedReadingLocation?.sessionID == location?.sessionID &&
            (displayedViewport?.size != viewport?.size || displayedViewport?.scale != viewport?.scale)
        displayedViewport = viewport
        displayedReadingLocation = location
        activePath = location.flatMap { location in
            locationResolver.activeEntryIndex(at: location)
                .map { locationResolver.entries[$0].path }
        }
        guard !isQuickNavigationActive, !isFilterFieldFocused, filterQuery.isEmpty,
              !(reflowed && isFollowingSuspended) else { return }
        setSelectedPath(activePath)

        // Manual outline browsing resumes following only after the pointer leaves
        // and the document moves again. Merely closing search never steals the scroll.
        if positionChanged, !isPointerInside {
            isFollowingSuspended = false
        }
        guard !isFollowingSuspended, let activePath else { return }
        var expanded = false
        for length in 1..<activePath.count {
            if collapsedPaths.remove(Array(activePath.prefix(length))) != nil { expanded = true }
        }
        if expanded { renderOutlineRows() }
        revealSelectedRow()
    }

    private func setSelectedPath(_ path: [Int]?) {
        guard selectedPath != path else { return }
        let previousPath = selectedPath
        selectedPath = path
        for changedPath in [previousPath, path].compactMap({ $0 }) {
            guard let row = rowViewCache[changedPath] else { continue }
            let isSelected = changedPath == path
            row.updateAppearance(
                attributedTitle: attributedTitle(for: row.node, isSelected: isSelected),
                isExpanded: collapsedPaths.contains(changedPath) == false,
                isSelected: isSelected
            )
        }
    }

    private func revealSelectedRow() {
        guard let selectedPath,
              let row = renderedRows.first(where: { $0.path == selectedPath }),
              scrollView.contentSize.height > 0 else { return }
        let visible = scrollView.contentView.bounds
        let frame = row.frame
        let nextY: CGFloat
        if frame.minY < visible.minY {
            nextY = frame.minY
        } else if frame.maxY > visible.maxY {
            nextY = min(frame.minY, frame.maxY - visible.height)
        } else {
            return
        }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(nextY, 0)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func renderOutlineRows() {
        renderedRows = visibleRows()
        if nodes.isEmpty {
            rowViewCache.removeAll()
            rowsContainerView.subviews.forEach { $0.removeFromSuperview() }
        }

        let showsNoMatches = filterQuery.isEmpty == false
            && nodes.isEmpty == false
            && renderedRows.isEmpty
        emptyStateLabel.stringValue = showsNoMatches ? L10n.text("No matching headings.", "没有匹配的标题。") : ""
        emptyStateLabel.isHidden = !showsNoMatches
        scrollView.isHidden = nodes.isEmpty || showsNoMatches

        updateExpansionToggleButton()
        layoutOutlineRows()
        preferredContentHeightDidChange?()
    }

    func preferredContentHeight(for width: CGFloat, limit: CGFloat) -> CGFloat {
        loadViewIfNeeded()

        if CGFloat(renderedRows.count) * OutlineRowView.minimumHeight >= limit { return limit }
        let rowWidth = max(width, 1)
        let rowsHeight = renderedRows.enumerated().reduce(CGFloat.zero) { partialHeight, entry in
            let row = entry.element
            let title = attributedTitle(
                for: row.node,
                isSelected: selectedPath == row.path
            )
            let rowHeight = OutlineRowView.fittingHeight(
                for: title,
                level: row.level,
                rowWidth: rowWidth
            )
            let spacing = entry.offset == renderedRows.count - 1 ? 0 : Self.rowSpacing
            return partialHeight + rowHeight + spacing
        }
        let bodyHeight = renderedRows.isEmpty
            ? max(ceil(emptyStateLabel.intrinsicContentSize.height) + 4, OutlineRowView.minimumHeight)
            : rowsHeight
        let fixedChromeHeight = Self.headerTopInset + Self.filterHeight + Self.filterToBodySpacing

        return ceil(fixedChromeHeight + bodyHeight)
    }

    private var rowWidth: CGFloat { max(scrollView.contentSize.width, scrollView.bounds.width, 1) }

    private func layoutOutlineRows() {
        guard isViewLoaded else { return }
        let visibleWidth = rowWidth
        var nextY: CGFloat = 0
        // Avoid measuring long titles at one character per line before the first layout.
        for index in renderedRows.indices {
            let row = renderedRows[index]
            let height = visibleWidth <= 1 ? OutlineRowView.minimumHeight : OutlineRowView.fittingHeight(
                for: attributedTitle(for: row.node), level: row.level, rowWidth: visibleWidth
            )
            renderedRows[index].frame = NSRect(x: 0, y: nextY, width: visibleWidth, height: height)
            nextY += height + Self.rowSpacing
        }
        mountedRange = nil
        let height = max(nextY - Self.rowSpacing, 1)
        rowsContainerView.frame = NSRect(x: 0, y: 0, width: visibleWidth, height: height)
        if outlineDocumentView.frame.size != rowsContainerView.frame.size {
            outlineDocumentView.setFrameSize(rowsContainerView.frame.size)
        }
        let maximumY = max(height - scrollView.contentSize.height, 0)
        let currentY = scrollView.contentView.bounds.origin.y
        if currentY > maximumY || currentY < 0 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(currentY, 0), maximumY)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        scrollView.lockHorizontalPosition()
        mountVisibleRows()
    }

    // Keep one screen of rows above and below the viewport. Their frames remain
    // addressable for keyboard navigation even when a row has no view yet.
    fileprivate func mountVisibleRows() {
        let bounds = scrollView.contentView.bounds
        let margin = max(bounds.height, OutlineRowView.minimumHeight * 8)
        func row(at y: CGFloat) -> Int {
            var low = 0, high = renderedRows.count
            while low < high {
                let mid = (low + high) / 2
                if renderedRows[mid].frame.maxY < y { low = mid + 1 } else { high = mid }
            }
            return low
        }
        let start = row(at: bounds.minY - margin)
        let end = min(row(at: bounds.maxY + margin) + 1, renderedRows.count)
        let range = start..<end
        guard range != mountedRange else { return }
        let refresh = mountedRange == nil
        mountedRange = range
        let rows = renderedRows[range]
        let wanted = Set(rows.map(\.path))
        for (path, row) in rowViewCache where !wanted.contains(path) {
            row.removeFromSuperview()
            rowViewCache.removeValue(forKey: path)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false

            for row in rows where refresh || rowViewCache[row.path] == nil {
                let title = attributedTitle(
                    for: row.node,
                    isSelected: selectedPath == row.path
                )
                let isExpanded = collapsedPaths.contains(row.path) == false
                let rowView = existingOrNewRowView(for: row, attributedTitle: title, isExpanded: isExpanded)
                rowView.updateAppearance(
                    attributedTitle: title,
                    isExpanded: isExpanded,
                    isSelected: selectedPath == row.path
                )
                if rowView.superview == nil {
                    rowsContainerView.addSubview(rowView)
                }
                rowView.applyManualFrame(row.frame)
            }
        }
    }

    private func existingOrNewRowView(
        for row: VisibleRow,
        attributedTitle: NSAttributedString,
        isExpanded: Bool
    ) -> OutlineRowView {
        let rowKey = row.path
        if let cachedRowView = rowViewCache[rowKey] {
            return cachedRowView
        }

        let rowView = OutlineRowView(
            node: row.node,
            path: row.path,
            level: row.level,
            attributedTitle: attributedTitle,
            isExpandable: row.node.children.isEmpty == false && filterQuery.isEmpty,
            isExpanded: isExpanded,
            isSelected: selectedPath == row.path,
            onActivate: { [weak self] node in
                self?.activate(node: node, at: row.path)
            },
            onToggleExpansion: { [weak self] in
                self?.toggleNodeExpansion(at: row.path)
            }
        )
        rowView.translatesAutoresizingMaskIntoConstraints = true
        rowViewCache[rowKey] = rowView
        return rowView
    }

    private func activate(node: OutlineNode, at path: [Int]) {
        setSelectedPath(path)

        guard let destination = node.destination else { return }
        let location = OutlineReadingLocation.capture(from: documentStore, windowID: windowID)
        let targetSessionID = node.sourceSessionID.flatMap { sourceID in
            location?.matches(sourceID) == true ? location?.sessionID : sourceID
        } ?? location?.sessionID
        guard let targetSessionID else { return }

        onNavigationRequested?(OutlineNavigationRequest(sessionID: targetSessionID, destination: destination))
    }

    private func toggleNodeExpansion(at path: [Int]) {
        isFollowingSuspended = true
        if collapsedPaths.contains(path) {
            collapsedPaths.remove(path)
        } else {
            collapsedPaths.insert(path)
        }
        renderOutlineRows()
    }

    @objc
    private func toggleOutlineExpansion(_ sender: NSButton) {
        guard expandablePaths.isEmpty == false else { return }
        isFollowingSuspended = true

        if collapsedPaths.isEmpty {
            collapsedPaths = expandablePaths
        } else {
            collapsedPaths.removeAll()
        }
        renderOutlineRows()
    }

    private func updateExpansionToggleButton() {
        expansionToggleButton.isEnabled = filterQuery.isEmpty && expandablePaths.isEmpty == false
        let hasCollapsedRows = collapsedPaths.isEmpty == false
        let symbolName = hasCollapsedRows ? "chevron.right" : "chevron.down"
        let accessibilityDescription = hasCollapsedRows ? L10n.text("Expand outline", "展开目录") : L10n.text("Collapse outline", "收起目录")
        expansionToggleButton.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityDescription
        )
        expansionToggleButton.toolTip = accessibilityDescription
        expansionToggleButton.contentTintColor = NightModeStyle.tertiaryTextColor
    }

    private func visibleRows() -> [VisibleRow] {
        if filterQuery.isEmpty == false {
            return filteredRows(in: nodes, level: 0, prefix: [])
        }

        var rows: [VisibleRow] = []

        func append(nodes: [OutlineNode], level: Int, prefix: [Int]) {
            for (index, node) in nodes.enumerated() {
                let path = prefix + [index]
                rows.append(VisibleRow(node: node, path: path, level: level))
                if node.children.isEmpty == false, collapsedPaths.contains(path) == false {
                    append(nodes: node.children, level: level + 1, prefix: path)
                }
            }
        }

        append(nodes: nodes, level: 0, prefix: [])
        return rows
    }

    private func filteredRows(in nodes: [OutlineNode], level: Int, prefix: [Int]) -> [VisibleRow] {
        var rows: [VisibleRow] = []
        for (index, node) in nodes.enumerated() {
            let path = prefix + [index]
            let matchingDescendants = filteredRows(
                in: node.children,
                level: level + 1,
                prefix: path
            )
            guard node.title.localizedCaseInsensitiveContains(filterQuery)
                    || matchingDescendants.isEmpty == false else { continue }
            rows.append(VisibleRow(node: node, path: path, level: level))
            rows.append(contentsOf: matchingDescendants)
        }
        return rows
    }

    private static func expandablePaths(in nodes: [OutlineNode]) -> Set<[Int]> {
        var paths = Set<[Int]>()

        func collect(nodes: [OutlineNode], prefix: [Int]) {
            for (index, node) in nodes.enumerated() {
                let path = prefix + [index]
                if node.children.isEmpty == false {
                    paths.insert(path)
                    collect(nodes: node.children, prefix: path)
                }
            }
        }

        collect(nodes: nodes, prefix: [])
        return paths
    }

    private func font(for node: OutlineNode) -> NSFont {
        node.isDocumentRoot
            ? .systemFont(ofSize: Self.outlineFontSize, weight: .semibold)
            : .systemFont(ofSize: Self.outlineFontSize, weight: .regular)
    }

    private func paragraphStyle() -> NSParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byCharWrapping
        paragraphStyle.minimumLineHeight = Self.wrappedLineHeight
        paragraphStyle.maximumLineHeight = Self.wrappedLineHeight
        paragraphStyle.lineSpacing = 0
        return paragraphStyle
    }

    private func textAttributes(
        for node: OutlineNode,
        isSelected: Bool
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: font(for: node),
            .foregroundColor: node.isDocumentRoot || isSelected
                ? NightModeStyle.primaryTextColor
                : NightModeStyle.secondaryTextColor,
            .paragraphStyle: paragraphStyle(),
        ]
    }

    private func attributedTitle(
        for node: OutlineNode,
        isSelected: Bool = false
    ) -> NSAttributedString {
        NSAttributedString(
            string: node.title,
            attributes: textAttributes(for: node, isSelected: isSelected)
        )
    }

    var testingSelectedPath: [Int]? { selectedPath }
    var testingActivePath: [Int]? { activePath }

    func testingSetPointerInside(_ isInside: Bool) {
        isPointerInside = isInside
    }

}
