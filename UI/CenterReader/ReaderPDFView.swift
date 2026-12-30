import AppKit
import PDFKit

enum BookScrollAxis {
    case undecided
    case horizontal
    case vertical
}

final class SereinWordmarkView: NSView {
    private static let font: NSFont = {
        let family = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 100), toFamily: "Baskerville")
        return NSFontManager.shared.convert(family, toHaveTrait: .italicFontMask)
    }()
    private static let ink = NSAttributedString(string: "Serein", attributes: [.font: font])
        .boundingRect(with: .zero, options: .usesDeviceMetrics)

    static func height(forWidth width: CGFloat) -> CGFloat {
        ceil(width * ink.height / ink.width)
    }

    var fitsInk = false {
        didSet { if oldValue != fitsInk { needsDisplay = true } }
    }

    var textColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: textColor]
        if fitsInk {
            guard bounds.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Serein", attributes: attributes))
            let scale = bounds.width / Self.ink.width
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            context.textPosition = CGPoint(x: -Self.ink.minX, y: -Self.ink.minY)
            CTLineDraw(line, context)
            context.restoreGState()
            return
        }
        let text = "Serein" as NSString
        let size = text.size(withAttributes: attributes)
        let scale = min(bounds.width * 0.82 / size.width, bounds.height * 0.65 / size.height)
        guard scale > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(
            by: bounds.midX - size.width * scale / 2,
            yBy: bounds.midY + bounds.height * 0.04 - size.height * scale / 2
        )
        transform.scale(by: scale)
        transform.concat()
        text.draw(at: .zero, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class ReaderSurfaceView: NSView {
    var onOpenURLs: (([URL]) -> Void)?
    var onAppearanceChanged: (() -> Void)?

    private let dropHighlightView = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        configureDropHighlight()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }

    override func layout() {
        super.layout()
        guard bounds.origin.x.isFinite,
              bounds.origin.y.isFinite,
              bounds.width.isFinite,
              bounds.height.isFinite else {
            dropHighlightView.frame = .zero
            return
        }
        dropHighlightView.frame = NSRect(
            x: bounds.minX + 12,
            y: bounds.minY + 12,
            width: max(bounds.width - 24, 0),
            height: max(bounds.height - 24, 0)
        )
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggingContainsOpenableURLs(sender) else { return [] }
        setDropHighlightVisible(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingContainsOpenableURLs(sender) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropHighlightVisible(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingContainsOpenableURLs(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { setDropHighlightVisible(false) }
        let urls = draggedFileURLs(from: sender)
        guard urls.isEmpty == false else { return false }
        onOpenURLs?(urls)
        return true
    }

    private func configureDropHighlight() {
        dropHighlightView.wantsLayer = true
        dropHighlightView.isHidden = true
        dropHighlightView.layer?.cornerRadius = 10
        dropHighlightView.layer?.backgroundColor = NSColor.clear.cgColor
        dropHighlightView.layer?.borderWidth = 1.5
        addSubview(dropHighlightView)
    }

    private func setDropHighlightVisible(_ visible: Bool) {
        guard dropHighlightView.isHidden == visible else { return }
        dropHighlightView.isHidden = !visible
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dropHighlightView.layer?.borderColor = NightModeStyle.secondaryTextColor.withAlphaComponent(0.45).cgColor
        }
    }

    private func draggingContainsOpenableURLs(_ sender: NSDraggingInfo) -> Bool {
        draggedFileURLs(from: sender).isEmpty == false
    }

    private func draggedFileURLs(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: options
        ) as? [URL] else {
            return []
        }
        return urls
    }
}

/// Strips horizontal trackpad/mouse-wheel deltas before AppKit applies them.
enum ScrollWheelHorizontalStripper {
    static func hasHorizontalComponent(_ event: NSEvent) -> Bool {
        abs(event.scrollingDeltaX) > 0.001 || abs(event.deltaX) > 0.001
    }

    static func isHorizontalOnly(_ event: NSEvent) -> Bool {
        hasHorizontalComponent(event)
            && abs(event.scrollingDeltaY) < 0.1
            && abs(event.deltaY) < 0.1
    }

    static func verticalOnly(from event: NSEvent) -> NSEvent? {
        guard hasHorizontalComponent(event),
              let cgEvent = event.cgEvent?.copy() else { return event }
        // Axis2 is horizontal on macOS scroll-wheel CGEvents.
        cgEvent.setDoubleValueField(.scrollWheelEventDeltaAxis2, value: 0)
        cgEvent.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        return NSEvent(cgEvent: cgEvent)
    }
}

/// Constrains scrolling before bounds change, preserving centered page margins.
final class PDFReaderClipView: NSClipView {
    // The reader maintains centered margins and scroll limits on the main
    // thread. Concurrent scrolling can display a different position before
    // those constraints run, then visibly snap back when bounds synchronize.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    /// When non-nil, every horizontal scroll/bounds change is forced to this X.
    var forcedOriginX: CGFloat?
    weak var pdfView: PDFView?
    var onResize: ((PDFReaderClipView) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?(self)
    }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        // AppKit pins origin to documentView.frame.min when content is smaller
        // than the clip, which cancels centering done via frame.origin. Keep
        // origin at zero so those frame offsets stay visible as margins.
        guard let documentView else { return bounds }
        if documentView.frame.width <= bounds.width + 0.5 {
            bounds.origin.x = 0
        }
        if documentView.frame.height <= bounds.height + 0.5 {
            bounds.origin.y = 0
        } else if let paperBounds = paperBounds(), paperBounds.height > bounds.height {
            bounds.origin.y = min(max(bounds.origin.y, paperBounds.minY), paperBounds.maxY - bounds.height)
        }
        if let forcedOriginX {
            bounds.origin.x = forcedOriginX
        }
        return bounds
    }

    private func paperBounds() -> NSRect? {
        guard let pdfView, let document = pdfView.document, document.pageCount > 0 else { return nil }
        let indices: [Int]
        switch pdfView.displayMode {
        case .singlePageContinuous:
            indices = [0, document.pageCount - 1]
        case .twoUpContinuous:
            indices = [0, 1, document.pageCount - 2, document.pageCount - 1]
        case .singlePage:
            guard let page = pdfView.currentPage else { return nil }
            indices = [document.index(for: page)]
        case .twoUp:
            guard let page = pdfView.currentPage else { return nil }
            let index = document.index(for: page)
            let lead = pdfView.displaysAsBook && index > 0 ? (index - 1) / 2 * 2 + 1 : index / 2 * 2
            indices = pdfView.displaysAsBook && lead == 0 ? [0] : [lead, lead + 1]
        @unknown default:
            return nil
        }
        // Convert actual paper edges, excluding PDFKit's outer page margins.
        // Interior page gaps and fully visible, centered pages stay unchanged.
        return Set(indices).filter { (0..<document.pageCount).contains($0) }.compactMap {
            document.page(at: $0)
        }.reduce(nil) { (bounds: NSRect?, page) in
            let rect = convert(pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
            return bounds.map { $0.union(rect) } ?? rect
        }
    }

    override func scroll(to newOrigin: NSPoint) {
        applyConstrainedOrigin(clampedOrigin(for: newOrigin), proposed: newOrigin) { origin in
            super.scroll(to: origin)
        }
    }

    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        // PDFKit also sets bounds while rebuilding page geometry. Constrain
        // scrolling in scroll(to:), without clipping those layout adjustments.
        let origin = NSPoint(x: forcedOriginX ?? newOrigin.x, y: newOrigin.y)
        applyConstrainedOrigin(origin, proposed: newOrigin) { origin in
            super.setBoundsOrigin(origin)
        }
    }

    private func clampedOrigin(for origin: NSPoint) -> NSPoint {
        constrainBoundsRect(NSRect(origin: origin, size: bounds.size)).origin
    }

    private func applyConstrainedOrigin(
        _ origin: NSPoint,
        proposed: NSPoint,
        apply: (NSPoint) -> Void
    ) {
        // Reject boundary overscroll before observers or layer actions can
        // display it; correcting it in boundsDidChange causes a visible jitter.
        guard origin != proposed else {
            apply(origin)
            return
        }
        // PDFKit's scaled page edges can differ by floating-point roundoff.
        guard abs(origin.x - bounds.origin.x) > 0.000001
            || abs(origin.y - bounds.origin.y) > 0.000001 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(origin)
        CATransaction.commit()
    }
}

final class ReaderPDFView: PDFView {
    let commentIcons = CommentIconPlacement()
    lazy var mathPages = MathPageCache()
    var onMathCopyCompleted: ((MathCopyResult) -> Void)?
    var mathCopyTask: Task<Void, Never>?
    // PDFKit reads its native document getter from the form-filling queue.
    // Clear our UI cache explicitly without overriding that getter in Swift.
    func setReaderDocument(_ document: PDFDocument?) {
        mathCopyTask?.cancel()
        mathCopyTask = nil
        areaSelectionOverlay?.cancel()
        commentIcons.retainPages([])
        unindexedSelection = nil
        textSelectionAnchor = nil
        selectionPress = nil
        selectionOverlay?.removeFromSuperview()
        selectionOverlay = nil
        self.document = document
    }
    var onLayoutCompleted: (() -> Void)?
    var onInternalLinkNavigationRequested: ((PDFDestination) -> Bool)?
    var onInternalLinkPreviewRequested: ((PDFDestination, NSRect) -> Bool)?
    var onInternalLinkSplitRequested: ((PDFDestination) -> Bool)?
    // Retain the page position across mouse down/up. The window may finish
    // resizing its sidebars while a click is in progress.
    struct AnnotationClick {
        let event: NSEvent
        let page: PDFPage
        let point: NSPoint
    }
    var onAnnotationActivationRequested: ((AnnotationClick) -> Bool)?
    var onUserMagnificationRequested: ((NSEvent) -> Void)?
    var onZoomInRequested: (() -> Void)?
    var onZoomOutRequested: (() -> Void)?
    var shouldAllowUserMagnification: (() -> Bool)?
    var onPointerMoved: ((NSEvent?) -> Void)?
    var contextMenuProvider: ((NSEvent) -> NSMenu?)?
    weak var areaSelectionOverlay: ReaderAreaSelectionView?

    private var pointerTrackingArea: NSTrackingArea?
    private var textSelectionAnchor: (page: PDFPage, point: NSPoint)?
    private var selectionPress: (click: AnnotationClick, annotation: Bool, dragged: Bool)? {
        didSet {
            if selectionPress == nil {
                selectionAutoscroll?.cancel()
                selectionAutoscroll = nil
            }
        }
    }
    private var selectionAutoscroll: Task<Void, Never>?
    private var unindexedSelection: MathPDFSelection?
    private var observesSelection = false
    var selectionOverlay: ReaderSelectionOverlay?
    nonisolated(unsafe) private var textSelectionMouseMonitor: Any?

    // PDFView discards a selection with no text ranges. A standalone glyph
    // without a Unicode mapping can still have a known shape and position.
    override var currentSelection: PDFSelection? {
        get { super.currentSelection ?? unindexedSelection }
        set {
            let wasUnindexed = unindexedSelection != nil
            unindexedSelection = nil
            super.currentSelection = newValue
            if let selection = newValue as? MathPDFSelection, !selection.hasNativeRanges {
                unindexedSelection = selection
            }
            if wasUnindexed || unindexedSelection != nil { refreshTextSelection() }
        }
    }

    override func clearSelection() {
        unindexedSelection = nil
        super.clearSelection()
        if selectionOverlay != nil { refreshTextSelection() }
    }

    override func copy(_ sender: Any?) {
        guard let selection = currentSelection as? MathPDFSelection, selection.hasCorrectedText else {
            super.copy(sender)
            return
        }
        guard document?.canCopyContents == true, let text = selection.string else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !observesSelection && window != nil {
            for name: Notification.Name in [.PDFViewSelectionChanged, .PDFViewScaleChanged, .PDFViewVisiblePagesChanged] {
                NotificationCenter.default.addObserver(self, selector: #selector(refreshTextSelection), name: name, object: self)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(endWindowDrag(_:)),
                                                   name: NSWindow.didResignKeyNotification, object: nil)
            observesSelection = true
        }
        selectionPress = nil
        refreshTextSelection()
        if let textSelectionMouseMonitor {
            NSEvent.removeMonitor(textSelectionMouseMonitor)
            self.textSelectionMouseMonitor = nil
        }
        textSelectionAnchor = nil
        guard window != nil else {
            mathCopyTask?.cancel()
            return
        }
        textSelectionMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, event.window === self.window,
                      !self.isHiddenOrHasHiddenAncestor else { return false }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(point),
                      let hit = self.window?.contentView?.hitTest(event.locationInWindow),
                      hit === self || hit.isDescendant(of: self) else { return false }
                return self.handleTextSelectionMouseDown(event)
            }
            return handled ? nil : event
        }
    }

    deinit {
        if let textSelectionMouseMonitor {
            NSEvent.removeMonitor(textSelectionMouseMonitor)
        }
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        []
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        nil
    }

    override func layout() {
        super.layout()
        if selectionOverlay != nil { refreshTextSelection() }
        onLayoutCompleted?()
    }

    override func layoutDocumentView() {
        super.layoutDocumentView()
        if selectionOverlay != nil { refreshTextSelection() }
        onLayoutCompleted?()
    }

    override func layoutSubtreeIfNeeded() {
        super.layoutSubtreeIfNeeded()
        onLayoutCompleted?()
    }

    override func updateTrackingAreas() {
        if let pointerTrackingArea {
            removeTrackingArea(pointerTrackingArea)
        }
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        pointerTrackingArea = trackingArea
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerMoved?(event)
        super.mouseEntered(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerMoved?(event)
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        onPointerMoved?(nil)
        super.mouseExited(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?(event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp.currentEvent,
           event.type != .leftMouseDown, event.type != .rightMouseDown {
            return super.hitTest(point)
        }
        let localPoint = convert(point, from: superview)
        if let event = NSApp.currentEvent,
           event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
           bounds.contains(localPoint) { return self }
        if let press = selectionPress, press.click.event === NSApp.currentEvent, bounds.contains(localPoint) { return self }
        if bounds.contains(localPoint), managedAnnotation(at: localPoint) != nil {
            return self
        }
        return super.hitTest(point)
    }

    private func managedAnnotation(at point: NSPoint) -> PDFAnnotation? {
        guard document?.canAddAnnotations == true, let page = page(for: point, nearest: false) else { return nil }
        let pagePoint = convert(point, to: page)
        return commentIcons.annotation(at: pagePoint, on: page)
            ?? HighlightService.highlightAnnotation(at: pagePoint, on: page)
    }

    private func handleTextSelectionMouseDown(_ event: NSEvent) -> Bool {
        selectionPress = nil
        guard !event.modifierFlags.contains(.control) else { return false }
        let point = convert(event.locationInWindow, from: nil)
        let endpoint = textEndpoint(at: point)
        if event.modifierFlags.intersection([.shift, .command, .option, .control]) == .shift,
           let anchor = textSelectionAnchor, let endpoint,
           let selection = textSelection(from: anchor, to: endpoint) {
            window?.makeFirstResponder(self)
            currentSelection = selection
            return true
        }
        textSelectionAnchor = internalLink(at: event) == nil && managedAnnotation(at: point) == nil ? endpoint : nil
        guard let start = textSelectionAnchor, event.clickCount == 1 || event.clickCount == 2,
              event.modifierFlags.intersection([.command, .option, .shift]).isEmpty,
              start.page.annotation(at: start.point) == nil,
              let layout = mathPages.layoutForHitTesting(start.page), layout.improvesSelection,
              layout.nearText(start.point) else { return false }
        if event.clickCount == 2 && layout.formula(at: start.point) == nil { return false }
        selectionPress = (AnnotationClick(event: event, page: start.page, point: start.point), false, false)
        return false
    }

    override func mouseDown(with event: NSEvent) {
        if let press = selectionPress, press.click.event === event {
            window?.makeFirstResponder(self)
            currentSelection = event.clickCount == 2 ? selectFormula(at: press.click.point, on: press.click.page) : nil
            return
        }
        selectionPress = nil
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if let link = internalLink(at: event) {
            if event.modifierFlags.contains(.command) {
                _ = onInternalLinkNavigationRequested?(link.destination)
            } else if event.modifierFlags.contains(.option) {
                _ = onInternalLinkSplitRequested?(link.destination)
            } else if onInternalLinkPreviewRequested?(link.destination, link.rect) != true {
                _ = onInternalLinkNavigationRequested?(link.destination)
            }
            return
        }
        if let onAnnotationActivationRequested, document?.canAddAnnotations == true,
           let start = textEndpoint(at: convert(event.locationInWindow, from: nil)) {
            let click = AnnotationClick(event: event, page: start.page, point: start.point)
            // A drag beginning inside marked text is still a text selection.
            if event.clickCount == 1, event.modifierFlags.intersection([.command, .option, .shift]).isEmpty,
               commentIcons.annotation(at: start.point, on: start.page) == nil,
               HighlightService.highlightAnnotation(at: start.point, on: start.page) != nil {
                window?.makeFirstResponder(self)
                currentSelection = nil
                selectionPress = (click, true, false)
                return
            }
            if onAnnotationActivationRequested(click) { return }
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press = selectionPress else { super.mouseDragged(with: event); return }
        let point = event.locationInWindow, start = press.click.event.locationInWindow
        guard press.dragged || hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
        selectionPress?.dragged = true
        selectionAutoscroll?.cancel()
        guard extendDrag(with: event) else { return }
        // AppKit stops delivering drag events when the pointer rests past
        // the edge. Keep using the last position until the next event.
        selectionAutoscroll = Task { [weak self] in
            repeat {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            } while !Task.isCancelled && self?.extendDrag(with: event) == true
        }
    }

    @objc private func endWindowDrag(_ note: Notification) {
        if note.object as? NSWindow === window { selectionPress = nil }
    }

    private func extendDrag(with event: NSEvent) -> Bool {
        guard let press = selectionPress, press.click.page.document === document, let documentView,
              window === event.window, !isHiddenOrHasHiddenAncestor else { return false }
        let prior = documentView.visibleRect.origin
        let scrolled = documentView.autoscroll(with: event)
        let local = convert(event.locationInWindow, from: nil)
        guard let page = page(for: local, nearest: true) else { return false }
        let end = (page, convert(local, to: page))
        currentSelection = textSelection(from: (press.click.page, press.click.point), to: end)
        return scrolled && documentView.visibleRect.origin != prior
    }

    private func textSelection(from anchor: (page: PDFPage, point: NSPoint),
                               to end: (page: PDFPage, point: NSPoint)) -> PDFSelection? {
        guard let document, anchor.page.document === document, end.page.document === document else { return nil }
        if let selection = geometricSelection(from: anchor, to: end) { return selection }
        let forward = document.index(for: anchor.page) <= document.index(for: end.page)
        let (first, last) = forward ? (anchor, end) : (end, anchor)
        return document.selection(from: first.page, at: first.point, to: last.page, at: last.point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let press = selectionPress else { super.mouseUp(with: event); return }
        selectionPress = nil
        if press.annotation, !press.dragged, press.click.page.document === document {
            _ = onAnnotationActivationRequested?(press.click)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    private func textEndpoint(at point: NSPoint) -> (page: PDFPage, point: NSPoint)? {
        guard let page = page(for: point, nearest: false) else { return nil }
        // PDFKit resolves insertion points in whitespace as well as inside glyphs.
        return (page, convert(point, to: page))
    }

    override func magnify(with event: NSEvent) {
        guard allowsUserMagnification else { return }
        onUserMagnificationRequested?(event)
    }

    override func smartMagnify(with event: NSEvent) {
        guard allowsUserMagnification else { return }
        onUserMagnificationRequested?(event)
        super.smartMagnify(with: event)
    }

    override func zoomIn(_ sender: Any?) {
        onZoomInRequested?()
    }

    override func zoomOut(_ sender: Any?) {
        onZoomOutRequested?()
    }

    private var allowsUserMagnification: Bool {
        shouldAllowUserMagnification?() ?? true
    }

    private func internalLink(at event: NSEvent) -> (destination: PDFDestination, rect: NSRect)? {
        let pointInView = convert(event.locationInWindow, from: nil)
        guard let page = page(for: pointInView, nearest: false) else { return nil }
        let pointOnPage = convert(pointInView, to: page)
        guard let annotation = page.annotations.first(where: {
            $0.type == "Link" && $0.bounds.contains(pointOnPage)
        }), let destination = ReferenceLinkDestination.resolve(annotation),
              let targetPage = destination.page,
              targetPage.document === document else { return nil }
        return (destination, convert(annotation.bounds, from: page))
    }
}

