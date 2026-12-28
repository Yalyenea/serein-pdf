import AppKit
import os
import PDFKit

/// Shared page grid for the all-pages overview and the navigator.
///
/// Thumbnails rasterize lazily: only cells inside (or one screen near) the
/// viewport render, off the main thread, at a pixel size capped for memory.
/// A cost-bounded cache recycles recently visited pages, far-offscreen cells
/// drop their bitmaps, and leaving overview releases everything immediately.
final class OverviewGridView: NSView, NSDraggingSource {
    enum Placement { case overview, sidebar }
    private let placement: Placement
    var onPageSelected: ((Int) -> Void)?
    var onCancel: (() -> Void)?
    var onMagnify: ((CGFloat) -> Void)?
    var onOrganize: (() -> Void)?
    private(set) var organizer: PDFPageOrganizer?
    private var browsingTools: PDFToolStrip?
    private(set) var toolbarEdge: PDFToolbarOptions.Edge?
    var toolbarWidth: CGFloat { toolbarEdge?.isVertical == true ? 54 : 0 }
    var toolbarHeight: CGFloat { toolbarEdge?.isVertical == false ? 54 : 0 }
    var onToolbarEdgeChanged: (() -> Void)?
    private static let pageDragType = NSPasteboard.PasteboardType("local.yfff.Serein.overview-pages")
    private var insertionLine: NSView?
    private(set) var currentPage = 0
    private(set) var selectedPage = 0
    private var typedPage = 0
    private var lastDigitTime: TimeInterval = 0
    private var needsInitialScroll = false
    private var pinchPage: Int?
    var isPreviewVisible: Bool { !preview.isHidden }
    private let preview = NSView()
    private let previewImage = NSImageView()
    private var previewTicket: OverviewRenderTicket?

    private let scrollView = NSScrollView()
    private let pagesContainer = FlippedClipContainer()
    /// Only the viewport neighborhood owns views. Long documents therefore keep
    /// a bounded number of AppKit/layer objects instead of one pair per page.
    private var visibleItemViews: [Int: OverviewPageItemView] = [:]
    private var reusableItemViews: [OverviewPageItemView] = []
    private var document: PDFDocument?
    private var pageCount: Int = 0
    private(set) var columns: Int = 1
    private(set) var cellSize: CGSize = .zero
    var pageWidth: CGFloat { cellSize.width }
    override var acceptsFirstResponder: Bool { placement == .overview }
    var topClearance: CGFloat {
        guard placement == .overview, let window, !window.styleMask.contains(.fullScreen),
              let button = window.standardWindowButton(.closeButton), !button.isHiddenOrHasHiddenAncestor else { return 0 }
        let frame = convert(button.bounds, from: button)
        return frame.intersects(bounds) ? max(0, bounds.maxY - frame.minY - 4) : 0
    }
    private var pageSize: CGSize {
        CGSize(width: cellSize.width, height: cellSize.height - OverviewGridLayout.captionHeight)
    }
    private var spacing: CGFloat = OverviewGridLayout.defaultCellSpacing
    private var edgeInset: CGFloat = OverviewGridLayout.defaultEdgeInset
    private var gridOrigin: CGPoint = .zero
    private var thumbnailGeneration = 0
    private var lastRenderedPixelSize: CGSize = .zero
    private var pendingRenderTickets: [Int: OverviewRenderTicket] = [:]
    private var pendingImageChanges = IndexSet()
    private var imageRefresh: DispatchWorkItem?

    /// Long-side pixel cap so fit-all cells on huge displays cannot allocate giant bitmaps.
    private static let maxThumbnailPixelLongSide: CGFloat = 1200
    /// Byte budget for recycled offscreen thumbnails; live cells are extra.
    private static let thumbnailCacheCostLimit = 48 * 1024 * 1024
    private static let maxConcurrentRenders = 2

    private let thumbnailCache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.totalCostLimit = thumbnailCacheCostLimit
        return cache
    }()

    private let renderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = maxConcurrentRenders
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(frame frameRect: NSRect = .zero, placement: Placement = .overview) {
        self.placement = placement
        super.init(frame: frameRect)
        configureHierarchy()
        // Scroll-wheel / momentum scrolling changes the clip view bounds;
        // observe them directly — NSScrollView does not propagate
        // reflectScrolledClipView to its superview, so overriding it here
        // would never fire.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleClipViewBoundsDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        previewTicket?.cancel()
        pendingRenderTickets.values.forEach { $0.cancel() }
        renderQueue.cancelAllOperations()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleClipViewBoundsDidChange() {
        refreshVisibleThumbnails()
    }

    func configure(document: PDFDocument?, currentPage: Int = 0) {
        let previousID = self.document.map { ObjectIdentifier($0) }
        let nextID = document.map { ObjectIdentifier($0) }
        guard previousID != nextID else { return }
        if let previous = self.document {
            NotificationCenter.default.removeObserver(self, name: .pdfPagesWillChange, object: previous)
        }
        if let document {
            NotificationCenter.default.addObserver(self, selector: #selector(prepareForPageChanges(_:)),
                                                   name: .pdfPagesWillChange, object: document)
        }
        dismissPreview()
        self.document = document
        self.currentPage = min(max(currentPage, 0), max((document?.pageCount ?? 0) - 1, 0))
        selectedPage = self.currentPage
        typedPage = 0
        pinchPage = nil
        needsInitialScroll = document != nil
        invalidateThumbnails(clearDisplayedImages: false)
        rebuildItems()
        if let document { organizer?.reload(document: document) }
        refreshVisibleThumbnails()
    }

    @objc private func prepareForPageChanges(_ note: Notification) {
        if let mapping = note.userInfo?["mapping"] as? PDFPageMapping { organizer?.prepareForChange(mapping) }
        dismissPreview()
        invalidateThumbnails(clearDisplayedImages: true)
        renderQueue.waitUntilAllOperationsAreFinished()
        configure(document: nil)
    }

    func applyLayout(
        columns: Int,
        cellSize: CGSize,
        spacing: CGFloat = OverviewGridLayout.defaultCellSpacing,
        edgeInset: CGFloat = OverviewGridLayout.defaultEdgeInset
    ) {
        let viewport = scrollView.contentView.documentVisibleRect
        let anchor = pinchPage ?? (itemFrame(at: selectedPage).intersects(viewport)
            ? selectedPage : centerVisibleIndex(viewport: viewport, pageCount: pageCount))
        let offset = itemFrame(at: anchor).midY - viewport.minY
        let keepAnchor = !needsInitialScroll && pageSize.height > 0 && viewport.height > 1
        self.columns = max(columns, 1)
        self.cellSize = CGSize(width: max(cellSize.width, 1), height: max(cellSize.height, 1))
        self.spacing = max(spacing, 0)
        self.edgeInset = max(edgeInset, 0)
        layoutItems()
        if keepAnchor {
            scroll(to: anchor, offset: min(max(offset, 0), viewport.height))
        }
        refreshVisibleThumbnails()
    }

    func refreshTheme() {
        let appearance = effectiveAppearance
        let theme = ThemeManager.shared.snapshot.descriptor(for: appearance)
        let surface = placement == .sidebar ? NSColor.clear : theme.color(for: .splitBackground, appearance: appearance)
        layer?.backgroundColor = surface.cgColor
        scrollView.backgroundColor = surface
        preview.layer?.backgroundColor = surface.withAlphaComponent(0.91).cgColor
        previewImage.contentFilters = NightModeStyle.makePDFContentFilters(for: appearance)
        updateInsertionColor()
        visibleItemViews.values.forEach { $0.refreshTheme() }
        browsingTools?.refresh()
        organizer?.refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden {
                removeBrowsingTools()
                endOrganizing()
                dismissPreview()
                invalidateThumbnails(clearDisplayedImages: true)
            } else {
                refreshVisibleThumbnails()
            }
        }
    }

    private func configureHierarchy() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = placement == .overview
        scrollView.backgroundColor = .clear
        scrollView.contentView.drawsBackground = placement == .overview
        scrollView.contentView.backgroundColor = .clear
        scrollView.documentView = pagesContainer

        pagesContainer.wantsLayer = true
        pagesContainer.layer?.backgroundColor = NSColor.clear.cgColor

        addSubview(scrollView)
        preview.isHidden = true
        preview.wantsLayer = true
        previewImage.wantsLayer = true
        previewImage.imageScaling = .scaleProportionallyUpOrDown
        preview.addSubview(previewImage)
        addSubview(preview)
    }

    private func rebuildItems() {
        recycleAllItems()

        scrollView.contentView.scroll(to: .zero)
        pageCount = document?.pageCount ?? 0
        layoutItems()
    }

    private func layoutItems() {
        guard pageCount > 0, cellSize.width > 1, cellSize.height > 1 else {
            pagesContainer.frame = .zero
            recycleAllItems()
            return
        }

        let cols = max(columns, 1)
        let rows = Int(ceil(Double(pageCount) / Double(cols)))
        let contentWidth =
            CGFloat(cols) * cellSize.width + CGFloat(max(cols - 1, 0)) * spacing + edgeInset * 2
        let contentHeight =
            CGFloat(rows) * cellSize.height + CGFloat(max(rows - 1, 0)) * spacing + edgeInset * 2

        // At least fill the clip so the surface color is continuous (no nested card).
        let viewport = scrollView.contentView.bounds.size
        let width = max(contentWidth, viewport.width)
        let height = max(contentHeight, viewport.height)
        pagesContainer.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let gridWidth =
            CGFloat(cols) * cellSize.width + CGFloat(max(cols - 1, 0)) * spacing
        let gridHeight =
            CGFloat(rows) * cellSize.height + CGFloat(max(rows - 1, 0)) * spacing
        let originX = max((width - gridWidth) / 2, edgeInset)
        let originY = placement == .sidebar ? edgeInset : max((height - gridHeight) / 2, edgeInset)
        gridOrigin = CGPoint(x: originX, y: originY)

        for (index, item) in visibleItemViews {
            item.frame = itemFrame(at: index)
        }
        if needsInitialScroll, viewport.height > 1 {
            needsInitialScroll = false
            centerSelection()
        }
    }

    // MARK: - Navigation

    var scrollOrigin: NSPoint {
        get { scrollView.contentView.bounds.origin }
        set {
            scrollView.contentView.scroll(to: newValue)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    func followPage(_ index: Int) {
        guard currentPage != index, (0..<pageCount).contains(index) else { return }
        visibleItemViews[currentPage]?.setCurrent(false)
        currentPage = index
        visibleItemViews[currentPage]?.setCurrent(true)
        select(index)
    }

    func reloadPageImages(_ pages: IndexSet?) {
        guard let pages else {
            invalidateThumbnails(clearDisplayedImages: false)
            refreshVisibleThumbnails(replacingImages: IndexSet(visibleItemViews.keys))
            if !preview.isHidden { showPreview() }
            return
        }
        for index in pages {
            pendingRenderTickets.removeValue(forKey: index)?.cancel()
            thumbnailCache.removeObject(forKey: NSNumber(value: index))
            if visibleItemViews[index] != nil || (!preview.isHidden && index == selectedPage) {
                pendingImageChanges.insert(index)
            }
        }
        guard !pendingImageChanges.isEmpty else { return }
        // Coalesce key repeats without blanking the previous image.
        imageRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushImageChanges() }
        imageRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }

    private func flushImageChanges() {
        imageRefresh?.cancel()
        imageRefresh = nil
        guard !pendingImageChanges.isEmpty else { return }
        let changed = pendingImageChanges
        pendingImageChanges.removeAll()
        if isHidden {
            for index in changed { visibleItemViews[index]?.clearThumbnail() }
        } else {
            refreshVisibleThumbnails(replacingImages: changed)
            if !preview.isHidden, changed.contains(selectedPage) { showPreview() }
        }
    }

    func centerSelection() {
        scroll(to: selectedPage, offset: scrollView.contentView.bounds.height / 2)
    }

    private func scroll(to index: Int, offset: CGFloat) {
        let clip = scrollView.contentView
        let maxY = max(0, pagesContainer.bounds.height - clip.bounds.height)
        let y = min(max(0, itemFrame(at: index).midY - offset), maxY)
        scrollOrigin = NSPoint(x: 0, y: y)
    }

    func pageFrameInWindow(at index: Int) -> NSRect {
        if let item = visibleItemViews[index] { return item.paperFrameInWindow }
        var frame = itemFrame(at: index)
        frame.size = pageSize
        return pagesContainer.convert(frame, to: nil)
    }

    func select(_ index: Int, center: Bool = false) {
        guard (0..<pageCount).contains(index) else { return }
        if organizer == nil { visibleItemViews[selectedPage]?.setSelected(false) }
        selectedPage = index
        if organizer == nil { visibleItemViews[index]?.setSelected(true) }
        if center {
            centerSelection()
        } else {
            pagesContainer.scrollToVisible(itemFrame(at: index).insetBy(dx: 0, dy: -5))
        }
        if !preview.isHidden { showPreview() }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        if event.type == .keyUp, event.keyCode == 49, !preview.isHidden {
            dismissPreview()
            return true
        }
        guard event.type == .keyDown, pageCount > 0 else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, key == "a", onOrganize != nil {
            if organizer == nil { onOrganize?() }
            organizer?.selectAll()
            return true
        }
        if let organizer {
            if flags.isEmpty, event.keyCode == 51 || event.keyCode == 117 {
                if !event.isARepeat { organizer.perform(.delete) }
                return true
            }
            if flags == .shift {
                let steps: [UInt16: Int] = [123: -1, 124: 1, 125: columns, 126: -columns]
                guard let step = steps[event.keyCode] else { return false }
                organizer.select(min(max(0, selectedPage + step), pageCount - 1), modifiers: flags)
                return true
            }
        }
        guard flags.isEmpty else { return false }
        let old = selectedPage
        defer {
            if let organizer, old != selectedPage { organizer.select(selectedPage, modifiers: []) }
        }
        if let digit = Int(key), (0...9).contains(digit) {
            let prefix = event.timestamp - lastDigitTime < 1 ? typedPage : 0
            let number = prefix * 10 + digit
            typedPage = number <= pageCount ? number : digit
            lastDigitTime = event.timestamp
            select(typedPage - 1, center: true)
            return true
        }
        typedPage = 0
        switch (event.keyCode, key) {
        case (123, _), (_, "h"): select(selectedPage - 1)
        case (124, _), (_, "l"): select(selectedPage + 1)
        case (126, _), (_, "k"): select(selectedPage - columns)
        case (125, _), (_, "j"):
            if selectedPage / columns < (pageCount - 1) / columns {
                select(min(selectedPage + columns, pageCount - 1))
            }
        case (36, _), (76, _): onPageSelected?(selectedPage)
        case (53, _): onCancel?()
        case (49, _):
            if !event.isARepeat { showPreview() }
        default: return false
        }
        return true
    }

    override func magnify(with event: NSEvent) {
        guard !isPreviewVisible else { return }
        if pinchPage == nil || event.phase.contains(.began) {
            let point = pagesContainer.convert(event.locationInWindow, from: nil)
            pinchPage = visibleItemViews.first { $0.value.frame.contains(point) }?.key
        }
        if event.magnification != 0 { onMagnify?(1 + event.magnification) }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { pinchPage = nil }
    }

    // MARK: - Hold Space to preview

    override func resignFirstResponder() -> Bool {
        dismissPreview()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(dismissPreview),
                               name: NSWindow.didResignKeyNotification, object: window)
        } else {
            dismissPreview()
        }
    }

    private func layoutPreview() {
        guard let page = document?.page(at: selectedPage) else { return }
        let size = page.displayedCropBox.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(max(bounds.width - 32, 1) / size.width, max(bounds.height - 32, 1) / size.height)
        let w = size.width * scale, h = size.height * scale
        previewImage.frame = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private func showPreview() {
        guard let document else { return }
        previewTicket?.cancel()
        preview.frame = bounds
        layoutPreview()
        let size = previewImage.frame.size
        previewImage.image = visibleItemViews[selectedPage]?.thumbnailImage
        preview.isHidden = false
        let ticket = OverviewRenderTicket(
            document: document, pageIndex: selectedPage,
            pixelSize: thumbnailPixelSize(for: size), pointSize: size, generation: thumbnailGeneration
        )
        previewTicket = ticket
        render(ticket, priority: .veryHigh)
    }

    @objc func dismissPreview() {
        previewTicket?.cancel()
        previewTicket = nil
        previewImage.image = nil
        preview.isHidden = true
    }

    // MARK: - Lazy thumbnail pipeline

    private func refreshVisibleThumbnails(replacingImages: IndexSet = []) {
        guard isHidden == false,
              document != nil,
              pageCount > 0,
              pageSize.width > 1, pageSize.height > 1 else { return }

        let pixelSize = thumbnailPixelSize(for: pageSize)
        if pixelSize != lastRenderedPixelSize {
            // Raster scale changed (zoom / resize): drop recycled bitmaps and stop
            // in-flight renders. Displayed stale thumbnails stay until replaced,
            // and only cells near the viewport re-render — not the whole document.
            lastRenderedPixelSize = pixelSize
            cancelPendingRenders()
            thumbnailCache.removeAllObjects()
        }

        let visibleRect = scrollView.contentView.documentVisibleRect
        guard visibleRect.width > 1, visibleRect.height > 1 else { return }
        // Prefetch roughly one screen around the viewport.
        let bufferedRect = visibleRect.insetBy(dx: -visibleRect.width, dy: -visibleRect.height)
        let wantedIndices = Set(
            OverviewGridLayout.visibleCellIndices(
                pageCount: pageCount,
                columns: columns,
                cellSize: cellSize,
                spacing: spacing,
                origin: gridOrigin,
                viewport: bufferedRect
            )
        )

        reconcileVisibleItems(with: wantedIndices)

        // Stop work that has left the prefetch window before enqueuing the new
        // neighborhood. Otherwise rapid scrolling accumulates stale PDFKit
        // rasterizations that can repopulate far-offscreen cells when done.
        let obsoletePendingIndices = pendingRenderTickets.keys.filter {
            wantedIndices.contains($0) == false
        }
        for index in obsoletePendingIndices {
            pendingRenderTickets.removeValue(forKey: index)?.cancel()
        }

        guard wantedIndices.isEmpty == false else { return }
        let centerIndex = centerVisibleIndex(viewport: visibleRect, pageCount: pageCount)
        for index in wantedIndices.sorted(by: { abs($0 - centerIndex) < abs($1 - centerIndex) }) {
            guard let item = visibleItemViews[index],
                  pendingRenderTickets[index] == nil,
                  replacingImages.contains(index) || itemNeedsRender(item) else { continue }
            // Recently visited pages come back from the cache without rasterizing.
            if let cached = thumbnailCache.object(forKey: NSNumber(value: index)) {
                item.setThumbnail(cached)
                continue
            }
            enqueueThumbnailRender(index: index, pixelSize: pixelSize)
        }
    }

    private func reconcileVisibleItems(with wantedIndices: Set<Int>) {
        let obsoleteIndices = visibleItemViews.keys.filter { wantedIndices.contains($0) == false }
        for index in obsoleteIndices {
            guard let item = visibleItemViews.removeValue(forKey: index) else { continue }
            item.clearThumbnail()
            item.removeFromSuperview()
            reusableItemViews.append(item)
        }

        for index in wantedIndices where visibleItemViews[index] == nil {
            let item = reusableItemViews.popLast() ?? makeItemView()
            item.frame = itemFrame(at: index)
            pagesContainer.addSubview(item)
            item.configure(index: index, current: index == currentPage, selected: isSelected(index))
            visibleItemViews[index] = item
        }
    }

    private func makeItemView() -> OverviewPageItemView {
        let item = OverviewPageItemView()
        item.onSelect = { [weak self] pageIndex in
            if let organizer = self?.organizer { organizer.select(pageIndex, modifiers: []) }
            else { self?.onPageSelected?(pageIndex) }
        }
        if placement == .overview {
            item.onPress = { [weak self] index, event in
                guard let self else { return false }
                if self.organizer != nil, event.clickCount == 2, event.modifierFlags.intersection([.command, .shift]).isEmpty {
                    self.onPageSelected?(index)
                    return false
                }
                return self.pressPage(index, flags: event.modifierFlags)
            }
            item.onMenu = { [weak self] index in
                guard let self else { return nil }
                if self.organizer == nil { self.onOrganize?() }
                return self.organizer?.menu(at: index)
            }
            item.onDrag = { [weak self] index, event in self?.beginMoving(index, event: event) }
        }
        return item
    }

    private func isSelected(_ index: Int) -> Bool {
        organizer?.selection.contains(index) ?? (index == selectedPage)
    }

    func updateSelectionRings() {
        for (i, item) in visibleItemViews { item.setSelected(isSelected(i)) }
    }

    func beginOrganizing(_ organizer: PDFPageOrganizer) {
        guard self.organizer == nil else { return }
        removeBrowsingTools()
        self.organizer = organizer
        registerForDraggedTypes([Self.pageDragType, .fileURL])
        addSubview(organizer.strip, positioned: .below, relativeTo: preview)
        organizer.refresh()
        needsLayout = true
    }

    func syncBrowsingTools(for reader: ReaderViewController) {
        let options = reader.documentStore.appConfiguration.layout.pdfToolbar
        guard !isHidden, organizer == nil, reader.isFocusedReader, options.visibility == .always else {
            removeBrowsingTools()
            return
        }
        if browsingTools == nil {
            let strip = PDFToolStrip(identifier: "overviewTools", store: reader.documentStore)
            strip.button("overview.zoomOut", "minus.magnifyingglass", ShortcutCommand.zoomOut.menuTitle) { [weak reader] _ in
                reader?.zoomOut()
            }
            strip.button("overview.zoomIn", "plus.magnifyingglass", ShortcutCommand.zoomIn.menuTitle) { [weak reader] _ in
                reader?.zoomIn()
            }
            strip.divider()
            strip.button("overview.organize", "rectangle.stack.badge.plus", ShortcutCommand.organizePages.menuTitle) { [weak reader] _ in
                reader?.organizePages()
            }
            strip.button("overview.done", "checkmark", L10n.text("Done", "完成"), pinned: true) { [weak reader] _ in
                reader?.setAllPagesOverviewActive(false)
            }
            addSubview(strip, positioned: .below, relativeTo: preview)
            browsingTools = strip
        }
        browsingTools?.refresh()
        setToolbarEdge(options.edge)
    }

    private func removeBrowsingTools() {
        guard let browsingTools else { return }
        browsingTools.removeFromSuperview()
        self.browsingTools = nil
        setToolbarEdge(nil)
    }

    func setToolbarEdge(_ edge: PDFToolbarOptions.Edge?) {
        guard edge != toolbarEdge else { return }
        toolbarEdge = edge
        needsLayout = true
        onToolbarEdgeChanged?()
    }

    func endOrganizing() {
        guard let organizer else { return }
        unregisterDraggedTypes()
        removeInsertionLine()
        organizer.strip.removeFromSuperview()
        self.organizer = nil
        setToolbarEdge(nil)
        updateSelectionRings()
        needsLayout = true
    }

    @discardableResult
    func pressPage(_ index: Int, flags: NSEvent.ModifierFlags) -> Bool {
        let starting = organizer == nil
        if starting && !flags.intersection([.command, .shift]).isEmpty { onOrganize?() }
        guard let organizer else {
            onPageSelected?(index)
            return false
        }
        if flags.intersection([.command, .shift]).isEmpty, organizer.selection.contains(index) {
            return true
        }
        organizer.select(index, modifiers: flags, initial: starting)
        return false
    }

    private func beginMoving(_ index: Int, event: NSEvent) {
        guard let organizer, organizer.selection.contains(index), document?.allowsDocumentAssembly == true,
              let item = visibleItemViews[index] else { return }
        let payload = NSPasteboardItem()
        payload.setString(String(index), forType: Self.pageDragType)
        let dragging = NSDraggingItem(pasteboardWriter: payload)
        let frame = convert(item.paperFrameInWindow, from: nil)
        dragging.setDraggingFrame(frame, contents: item.thumbnailImage)
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    private func insertion(at point: NSPoint) -> (index: Int, line: NSRect) {
        let row = max(0, Int(floor((point.y - gridOrigin.y + spacing / 2) / (cellSize.height + spacing))))
        let column = min(columns - 1, max(0, Int(floor((point.x - gridOrigin.x + spacing / 2) / (cellSize.width + spacing)))))
        let index = min(pageCount - 1, row * columns + column)
        let frame = itemFrame(at: index)
        let after = point.x >= frame.midX || point.y > frame.maxY + spacing / 2
        let x = after ? frame.maxX + spacing / 2 : frame.minX - spacing / 2
        return (index + (after ? 1 : 0), NSRect(x: x - 1.5, y: frame.minY, width: 3, height: frame.height))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard organizer != nil, pageCount > 0, document?.allowsDocumentAssembly == true else { return [] }
        let moving = sender.draggingSource as? OverviewGridView === self
        guard moving || !PDFMergeController.pdfURLs(from: sender.draggingPasteboard).isEmpty else { return [] }
        if let event = NSApp.currentEvent { _ = pagesContainer.autoscroll(with: event) }
        let marker = insertionLine ?? NSView()
        if insertionLine == nil {
            marker.wantsLayer = true
            marker.layer?.cornerRadius = 1.5
            pagesContainer.addSubview(marker)
            insertionLine = marker
            updateInsertionColor()
        }
        marker.frame = insertion(at: pagesContainer.convert(sender.draggingLocation, from: nil)).line
        return moving ? .move : .copy
    }

    private func updateInsertionColor() {
        guard let marker = insertionLine else { return }
        marker.effectiveAppearance.performAsCurrentDrawingAppearance {
            marker.layer?.backgroundColor = NightModeStyle.primaryTextColor.cgColor
        }
    }

    private func removeInsertionLine() {
        insertionLine?.removeFromSuperview()
        insertionLine = nil
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { removeInsertionLine() }
    override func draggingEnded(_ sender: NSDraggingInfo) { removeInsertionLine() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        removeInsertionLine()
        guard let organizer, pageCount > 0 else { return false }
        let target = insertion(at: pagesContainer.convert(sender.draggingLocation, from: nil)).index
        if sender.draggingSource as? OverviewGridView === self {
            organizer.move(before: target)
            return true
        }
        return organizer.insert(PDFMergeController.pdfURLs(from: sender.draggingPasteboard), at: target)
    }

    private func recycleAllItems() {
        for item in visibleItemViews.values {
            item.clearThumbnail()
            item.removeFromSuperview()
            reusableItemViews.append(item)
        }
        visibleItemViews.removeAll(keepingCapacity: true)
    }

    private func itemFrame(at index: Int) -> NSRect {
        let cols = max(columns, 1)
        let col = index % cols
        let row = index / cols
        let x = gridOrigin.x + CGFloat(col) * (cellSize.width + spacing)
        let y = gridOrigin.y + CGFloat(row) * (cellSize.height + spacing)
        return NSRect(x: x, y: y, width: cellSize.width, height: cellSize.height)
    }

    private func thumbnailPixelSize(for size: CGSize) -> NSSize {
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let longSide = max(size.width, size.height)
        let scale = min(backingScale, Self.maxThumbnailPixelLongSide / max(longSide, 1))
        return NSSize(
            width: max(size.width * scale, 1),
            height: max(size.height * scale, 1)
        )
    }

    private func centerVisibleIndex(viewport: CGRect, pageCount: Int) -> Int {
        let strideX = max(cellSize.width + spacing, 1)
        let strideY = max(cellSize.height + spacing, 1)
        let row = max(0, Int(floor((viewport.midY - gridOrigin.y) / strideY)))
        let col = max(0, Int(floor((viewport.midX - gridOrigin.x) / strideX)))
        return min(row * columns + col, max(pageCount - 1, 0))
    }

    /// Stale bitmaps (rendered for a previous cell size) stay displayed until
    /// the replacement arrives, so zoom never blanks the grid.
    private func itemNeedsRender(_ item: OverviewPageItemView) -> Bool {
        guard let image = item.thumbnailImage else { return true }
        return abs(image.size.width - pageSize.width) > 0.5
            || abs(image.size.height - pageSize.height) > 0.5
    }

    private func enqueueThumbnailRender(index: Int, pixelSize: NSSize) {
        guard let document else { return }
        let ticket = OverviewRenderTicket(
            document: document,
            pageIndex: index,
            pixelSize: pixelSize,
            pointSize: pageSize,
            generation: thumbnailGeneration
        )
        pendingRenderTickets[index] = ticket
        render(ticket)
    }

    private func render(_ ticket: OverviewRenderTicket, priority: Operation.QueuePriority = .normal) {
        // PDFKit reads on a stable document are safe off-main (PDFThumbnailView
        // rasterizes the same way); only the result hops back to the main thread.
        let operation = BlockOperation { [weak self, ticket] in
            guard ticket.isCancelled == false else { return }
            let image: NSImage? = autoreleasepool {
                guard let document = ticket.takeDocument(),
                      let page = document.page(at: ticket.pageIndex) else { return nil }
                return withExtendedLifetime(document) {
                    page.thumbnail(of: ticket.pixelSize, for: .cropBox)
                }
            }
            guard ticket.isCancelled == false else { return }
            if let image {
                image.size = ticket.pointSize
                ticket.storeResult(image)
            }

            DispatchQueue.main.async { [weak self, ticket] in
                guard let self else { return }
                if self.previewTicket === ticket {
                    self.previewTicket = nil
                    if let image = ticket.takeResult() { self.previewImage.image = image }
                    return
                }
                guard self.pendingRenderTickets[ticket.pageIndex] === ticket else { return }
                self.pendingRenderTickets[ticket.pageIndex] = nil
                guard self.thumbnailGeneration == ticket.generation,
                      let image = ticket.takeResult() else { return }
                self.thumbnailCache.setObject(
                    image,
                    forKey: NSNumber(value: ticket.pageIndex),
                    cost: ticket.costBytes
                )
                self.visibleItemViews[ticket.pageIndex]?.setThumbnail(image)
            }
        }
        operation.queuePriority = priority
        renderQueue.addOperation(operation)
    }

    private func cancelPendingRenders() {
        thumbnailGeneration += 1
        pendingRenderTickets.values.forEach { $0.cancel() }
        pendingRenderTickets.removeAll()
        if previewTicket == nil { renderQueue.cancelAllOperations() }
    }

    private func invalidateThumbnails(clearDisplayedImages: Bool) {
        imageRefresh?.cancel()
        imageRefresh = nil
        pendingImageChanges.removeAll()
        cancelPendingRenders()
        thumbnailCache.removeAllObjects()
        if clearDisplayedImages {
            visibleItemViews.values.forEach { $0.clearThumbnail() }
        }
    }

    /// The reader calls this when overview presentation ends so the auxiliary
    /// grid cannot keep the session's PDFDocument pinned.
    func releaseDocument() {
        configure(document: nil)
        reusableItemViews.removeAll()
    }

    override func layout() {
        super.layout()
        let height = max(0, bounds.height - topClearance)
        scrollView.frame = NSRect(x: toolbarEdge == .left ? toolbarWidth : 0,
                                  y: toolbarEdge == .bottom ? toolbarHeight : 0,
                                  width: max(0, bounds.width - toolbarWidth), height: max(0, height - toolbarHeight))
        (organizer?.strip ?? browsingTools)?.dock(in: NSRect(x: 0, y: 0, width: bounds.width, height: height))
        preview.frame = bounds
        if !preview.isHidden { layoutPreview() }
        layoutItems()
        refreshVisibleThumbnails()
    }
}

// MARK: - Testing support

extension OverviewGridView {
    var testingThumbnailImageIndices: Set<Int> {
        Set(visibleItemViews.compactMap { index, item in
            item.thumbnailImage == nil ? nil : index
        })
    }

    var testingPendingRenderIndices: Set<Int> {
        Set(pendingRenderTickets.keys).union(pendingImageChanges)
    }

    func testingThumbnailPointSize(at index: Int) -> CGSize? {
        visibleItemViews[index]?.thumbnailImage?.size
    }

    var testingLiveItemViewCount: Int { visibleItemViews.count }

    var testingReusableItemViewCount: Int { reusableItemViews.count }

    var testingHasDocument: Bool { document != nil }

    var testingRendersSuspended: Bool {
        get { renderQueue.isSuspended }
        set { renderQueue.isSuspended = newValue }
    }

    /// Moves the viewport without going through the scroll machinery, then
    /// runs the same refresh a real scroll would trigger.
    func testingScroll(to rect: CGRect) {
        scrollView.contentView.bounds.origin = rect.origin
        refreshVisibleThumbnails()
    }

    /// Scrolls through the real NSClipView notification path rather than
    /// manually invoking the thumbnail refresh used by `testingScroll`.
    @discardableResult
    func testingClipViewScroll(to point: NSPoint) -> Bool {
        let before = scrollView.contentView.bounds.origin
        scrollView.contentView.scroll(to: point)
        return scrollView.contentView.bounds.origin != before
    }

    /// Blocks until queued rasterizations have been applied on the main thread.
    func testingFlushRenders() {
        flushImageChanges()
        renderQueue.waitUntilAllOperationsAreFinished()
        let deadline = Date().addingTimeInterval(5)
        while pendingRenderTickets.isEmpty == false && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }
}

private final class FlippedClipContainer: NSView {
    override var isFlipped: Bool { true }
}

/// One off-main rasterization request plus its result slot.
/// `@unchecked Sendable` crosses only the render queue boundary.
private final class OverviewRenderTicket: @unchecked Sendable {
    let pageIndex: Int
    let pixelSize: NSSize
    let pointSize: CGSize
    let generation: Int
    let costBytes: Int

    private struct State {
        var document: PDFDocument?
        var isCancelled = false
        var result: NSImage?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        document: PDFDocument,
        pageIndex: Int,
        pixelSize: NSSize,
        pointSize: CGSize,
        generation: Int
    ) {
        self.state = OSAllocatedUnfairLock(uncheckedState: State(document: document))
        self.pageIndex = pageIndex
        self.pixelSize = pixelSize
        self.pointSize = pointSize
        self.generation = generation
        self.costBytes = Int(pixelSize.width * pixelSize.height) * 4
    }

    func cancel() {
        state.withLock {
            $0.isCancelled = true
            $0.document = nil
            $0.result = nil
        }
    }

    var isCancelled: Bool {
        state.withLock { $0.isCancelled }
    }

    /// Only an executing rasterization retains the document after cancellation.
    /// Queued tickets release it immediately, even while their queue is busy.
    func takeDocument() -> PDFDocument? {
        state.withLockUnchecked { state in
            defer { state.document = nil }
            return state.document
        }
    }

    func storeResult(_ image: NSImage) {
        state.withLock {
            guard $0.isCancelled == false else { return }
            $0.result = image
        }
    }

    func takeResult() -> NSImage? {
        state.withLock { state in
            defer { state.result = nil }
            return state.result
        }
    }
}
