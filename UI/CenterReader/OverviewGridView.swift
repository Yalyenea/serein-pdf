import AppKit
import os
import PDFKit

/// Seamless all-pages overview: pages sit on the reader surface with no chrome panel.
///
/// Thumbnails rasterize lazily: only cells inside (or one screen near) the
/// viewport render, off the main thread, at a pixel size capped for memory.
/// A cost-bounded cache recycles recently visited pages, far-offscreen cells
/// drop their bitmaps, and leaving overview releases everything immediately.
final class OverviewGridView: NSView {
    var onPageSelected: ((Int) -> Void)?
    var onCancel: (() -> Void)?
    var onMagnify: ((CGFloat) -> Void)?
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
    private var columns: Int = 1
    private var cellSize: CGSize = .zero
    var pageWidth: CGFloat { cellSize.width }
    override var acceptsFirstResponder: Bool { true }
    var topClearance: CGFloat {
        guard let window, !window.styleMask.contains(.fullScreen),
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

    override init(frame frameRect: NSRect) {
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
        dismissPreview()
        self.document = document
        self.currentPage = min(max(currentPage, 0), max((document?.pageCount ?? 0) - 1, 0))
        selectedPage = self.currentPage
        typedPage = 0
        pinchPage = nil
        needsInitialScroll = document != nil
        invalidateThumbnails(clearDisplayedImages: false)
        rebuildItems()
        refreshVisibleThumbnails()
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
        let surface = theme.color(for: .splitBackground, appearance: appearance)
        layer?.backgroundColor = surface.cgColor
        scrollView.backgroundColor = surface
        preview.layer?.backgroundColor = surface.withAlphaComponent(0.91).cgColor
        previewImage.contentFilters = NightModeStyle.makePDFContentFilters(for: appearance)
        visibleItemViews.values.forEach { $0.refreshTheme() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden {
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
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .clear
        scrollView.contentView.drawsBackground = true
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
        let originY = max((height - gridHeight) / 2, edgeInset)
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

    func centerSelection() {
        scroll(to: selectedPage, offset: scrollView.contentView.bounds.height / 2)
    }

    private func scroll(to index: Int, offset: CGFloat) {
        let clip = scrollView.contentView
        let maxY = max(0, pagesContainer.bounds.height - clip.bounds.height)
        let y = min(max(0, itemFrame(at: index).midY - offset), maxY)
        clip.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    func pageFrameInWindow(at index: Int) -> NSRect {
        var frame = itemFrame(at: index)
        frame.size = pageSize
        return pagesContainer.convert(frame, to: nil)
    }

    private func select(_ index: Int, center: Bool = false) {
        guard (0..<pageCount).contains(index) else { return }
        visibleItemViews[selectedPage]?.setSelected(false)
        selectedPage = index
        visibleItemViews[index]?.setSelected(true)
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
        guard event.type == .keyDown, pageCount > 0,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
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
        let size = page.bounds(for: .cropBox).size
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

    private func refreshVisibleThumbnails() {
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
                  itemNeedsRender(item) else { continue }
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
            item.configure(index: index, current: index == currentPage, selected: index == selectedPage)
            visibleItemViews[index] = item
        }
    }

    private func makeItemView() -> OverviewPageItemView {
        let item = OverviewPageItemView()
        item.onSelect = { [weak self] pageIndex in
            self?.onPageSelected?(pageIndex)
        }
        return item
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
        scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - topClearance))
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
        Set(pendingRenderTickets.keys)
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
