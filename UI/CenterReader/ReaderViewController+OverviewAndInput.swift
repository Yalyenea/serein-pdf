import AppKit
import PDFKit

extension ReaderViewController {
    private static let overviewDuration: TimeInterval = 0.36

    func organizePages() {
        guard let session = targetSession(), session.id == displayedSessionID,
              !session.isBlank, !presentationOverlay.isPresentationEnabled else { return }
        setAllPagesOverviewActive(true)
        guard isAllPagesOverviewActive, overviewGridView.organizer == nil else { return }
        overviewGridView.beginOrganizing(PDFPageOrganizer(reader: self, sessionID: session.id))
        reflowOverviewGrid(force: true)
        view.window?.makeFirstResponder(overviewGridView)
    }

    func setAllPagesOverviewActive(_ active: Bool) {
        guard active != isAllPagesOverviewActive else { return }
        if active {
            guard let document = pdfView.document, document.pageCount > 0 else { return }
            endPDFEditing()
            exitHighlightMode()
            annotationInteraction.dismissColorTools()
            referencePreview.close()
            pdfContainerView.pageCounterView.cancelEditing(restoreFocus: true)
            flushPendingReadingPositionWriteback()
            configureOverview(document: document)
            // Collapsing the sidebars can move and rescale the live page before the first frame.
            let pageIndex = overviewGridView.currentPage
            let origin = pageFrameInWindow(at: pageIndex)
            fadeOverviewLayout(entering: true)
            overviewGridView.isHidden = false
            onOverviewPresentationDidChange?(true)
            view.layoutSubtreeIfNeeded()
            reflowOverviewGrid(force: true)
            overviewGridView.layoutSubtreeIfNeeded()
            overviewGridView.centerSelection()
            view.window?.makeFirstResponder(overviewGridView)
            animateOverview(pageIndex: pageIndex, from: origin, entering: true)
        } else {
            leaveOverview(selecting: nil)
        }
        syncPDFTools()
        syncReadingFocusAvailability()
        syncPageCounter()
    }

    func configureOverview(document: PDFDocument) {
        overviewOrigin = currentReadingPosition()
        let page = pdfView.currentPage.map { document.index(for: $0) } ?? overviewOrigin?.pageIndex ?? 0
        overviewGridView.configure(document: document, currentPage: page)
        overviewLayoutSize = .zero
        reflowOverviewGrid(force: true)
    }

    private func leaveOverview(selecting index: Int?) {
        let pageIndex = index ?? overviewGridView.currentPage
        let frame = overviewGridView.pageFrameInWindow(at: pageIndex)
        // A visible edge thumbnail may fall outside the narrower reader once
        // the sidebars return. Measure visibility in the original grid.
        let isVisible = overviewGridView.convert(overviewGridView.bounds, to: nil).intersects(frame)
        fadeOverviewLayout(entering: false)
        overviewGridView.isHidden = true
        overviewGridView.releaseDocument()
        pdfContainerView.isHidden = false
        onOverviewPresentationDidChange?(false)
        defer { overviewOrigin = nil }
        guard let session = targetSession(), !session.isBlank, session.id == displayedSessionID,
              let document = pdfView.document else { return }

        // Restore the original viewport after the sidebars have reclaimed their
        // space, so a confirmed jump has the right origin in navigation history.
        if let origin = overviewOrigin, let page = document.page(at: origin.pageIndex) {
            applyProgrammaticDestination(page: page, point: origin.point, storePosition: origin)
        }
        if let index { _ = jumpToPage(index, recordHistory: true) }
        view.window?.makeFirstResponder(pdfView)
        animateOverview(pageIndex: pageIndex, from: isVisible ? frame : .zero, entering: false)
    }

    @discardableResult
    func toggleAllPagesOverview() -> Bool {
        setAllPagesOverviewActive(!isAllPagesOverviewActive)
        return isAllPagesOverviewActive
    }

    func adjustOverviewZoom(scale: CGFloat) {
        guard isAllPagesOverviewActive, let session = targetSession() else { return }
        let width = min(max(overviewGridView.pageWidth * scale, 56),
                        view.bounds.width - 2 * OverviewGridLayout.defaultEdgeInset)
        guard width > 0 else { return }
        documentStore.setOverviewPageWidth(width, for: session.id)
        reflowOverviewGrid(force: true)
    }

    func reflowOverviewGrid(force: Bool = false) {
        guard isAllPagesOverviewActive, let document = pdfView.document,
              let session = targetSession() else { return }
        let size = view.bounds.size
        guard size.width > 1, size.height > 1, force || overviewLayoutSize != size else { return }
        overviewLayoutSize = size

        let inset = OverviewGridLayout.defaultEdgeInset
        let available = CGSize(width: max(1, size.width - inset * 2 - overviewGridView.toolbarWidth),
                               height: max(1, size.height - inset * 2 - overviewGridView.topClearance - overviewGridView.toolbarHeight))
        let aspect = overviewPageAspect()
        let columns: Int
        let cellSize: CGSize
        if let manualWidth = session.overviewPageWidth {
            let width = min(manualWidth, available.width)
            columns = OverviewGridLayout.columnsForManualWidth(
                pageCount: document.pageCount, availableWidth: available.width, cellWidth: width
            )
            cellSize = CGSize(width: width, height: width * aspect + OverviewGridLayout.captionHeight)
        } else {
            let layout = OverviewGridLayout.computeFitAll(
                .init(pageCount: document.pageCount, availableSize: available, pageAspect: aspect)
            )
            columns = layout.columns
            cellSize = layout.cellSize
        }
        overviewGridView.applyLayout(columns: columns, cellSize: cellSize)
    }

    private func overviewPageAspect() -> CGFloat {
        guard let page = pdfView.document?.page(at: 0) else { return OverviewGridLayout.defaultPageAspect }
        let bounds = page.displayedCropBox
        guard bounds.width > 1 else { return OverviewGridLayout.defaultPageAspect }
        return max(bounds.height / bounds.width, 0.1)
    }

    func handleOverviewPageSelected(_ pageIndex: Int) {
        guard isAllPagesOverviewActive, pdfView.document?.page(at: pageIndex) != nil else { return }
        leaveOverview(selecting: pageIndex)
        syncPDFTools()
        syncReadingFocusAvailability()
        syncPageCounter()
    }

    private func fadeOverviewLayout(entering: Bool) {
        // The reader changes width during layout. Crossfade in the stable window coordinates.
        guard let content = view.window?.contentView else { return }
        ReaderPaneMotion.fade(content, duration: Self.overviewDuration * (entering ? 0.32 : 0.8))
    }

    private func pageFrameInWindow(at index: Int) -> NSRect {
        guard let page = pdfView.document?.page(at: index) else { return .zero }
        let frame = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
        return pdfView.convert(frame, to: nil)
    }

    private func animateOverview(pageIndex: Int, from origin: NSRect, entering: Bool) {
        let container = pdfContainerView
        container.layer?.removeAnimation(forKey: "overview")
        overviewGridView.layer?.removeAnimation(forKey: "overview")
        let page = pageFrameInWindow(at: pageIndex)
        guard ReaderPaneMotion.isEnabled(in: view), let layer = container.layer,
              !origin.isEmpty, !page.isEmpty else {
            container.isHidden = entering
            return
        }

        let source = container.convert(page, from: nil)
        let anchor = CGPoint(x: layer.anchorPoint.x * layer.bounds.width, y: layer.anchorPoint.y * layer.bounds.height)
        func transform(to frame: NSRect) -> CATransform3D {
            let target = container.convert(frame, from: nil)
            let scale = target.width / source.width
            var transform = CATransform3DMakeScale(scale, scale, 1)
            transform.m41 = target.midX - anchor.x - (source.midX - anchor.x) * scale
            transform.m42 = target.midY - anchor.y - (source.midY - anchor.y) * scale
            return transform
        }

        let motion = CABasicAnimation(keyPath: "transform")
        motion.fromValue = transform(to: origin)
        motion.toValue = entering ? transform(to: overviewGridView.pageFrameInWindow(at: pageIndex)) : CATransform3DIdentity
        motion.duration = Self.overviewDuration
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.36, 0, 0.28, 1)
        if entering {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = motion.duration
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.42, 1)
            overviewGridView.layer?.add(fade, forKey: "overview")
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, entering, self.isAllPagesOverviewActive,
                      self.pdfContainerView.layer?.animation(forKey: "overview") == nil else { return }
                self.pdfContainerView.isHidden = true
            }
        }
        layer.add(motion, forKey: "overview")
        CATransaction.commit()
    }

    var isNightModeEnabled: Bool {
        readerState.isNightModeEnabled
    }

    var isAnnotationModeEnabled: Bool {
        readerState.isAnnotationModeEnabled
    }

    var currentHighlightColor: HighlightColor {
        documentStore.appConfiguration.annotations.highlights.current
    }


    @discardableResult
    func toggleHorizontalPanLock() -> Bool {
        setHorizontalPanLockEnabled(!isHorizontalPanLocked)
        return isHorizontalPanLocked
    }

    func setHorizontalPanLockEnabled(_ enabled: Bool) {
        guard let session = targetSession(), !session.isBlank else { return }
        documentStore.setHorizontalPanLocked(enabled, for: session.id)
    }

    func applyHorizontalPanLock(_ enabled: Bool) {
        guard enabled != isHorizontalPanLocked else { return }
        isHorizontalPanLocked = enabled
        guard isViewLoaded else { return }
        (pdfClipView() as? PDFReaderClipView)?.forcedOriginX = nil
        configurePDFScrollBehaviorIfNeeded()
        if enabled { recenterDocumentViewIfNeeded() }
        updatePanLockIndicator()
    }

    func rewriteScrollEventIfNeeded(_ event: NSEvent, pointerIsOverPDF: Bool) -> NSEvent? {
        // Direct scrolling follows the hit view; momentum keeps its original
        // owner even when the pointer moves onto another view.
        if !pointerIsOverPDF, event.momentumPhase.isEmpty {
            resetVerticalPageGesture()
            resetBookPageTurnState()
            return event
        }
        let displayMode = targetSession()?.displayMode
        if handleVerticalPageScroll(event, pointerIsOverPDF: pointerIsOverPDF) {
            return nil
        }
        let phase = event.phase
        let momentumPhase = event.momentumPhase
        let startsGesture = phase.contains(.mayBegin) || phase.contains(.began)
        let endsGesture = phase.contains(.ended) || phase.contains(.cancelled)
        let endsMomentum = momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled)

        if startsGesture {
            resetBookPageTurnState()
            bookScrollGestureOwnedByReader = pointerIsOverPDF && displayMode?.usesBookLayout == true
        }

        let isPhaseLessBookInput = phase.isEmpty
            && momentumPhase.isEmpty
            && pointerIsOverPDF
            && displayMode?.usesBookLayout == true
        let isGestureLifecycleEvent = phase.isEmpty == false || momentumPhase.isEmpty == false
        let handlesOwnedGesture = isGestureLifecycleEvent
            && bookScrollGestureOwnedByReader
            && (displayMode?.usesBookLayout == true
                || consumeBookDirectScrollUntilEnd
                || consumeBookMomentumUntilEnd)
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
        var consumedBookScroll = false
        if handlesOwnedGesture || isPhaseLessBookInput {
            if event.modifierFlags.intersection(blockedModifiers).isEmpty {
                consumedBookScroll = handleBookScroll(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
                    hasScrollPhase: isGestureLifecycleEvent,
                    isMomentum: momentumPhase.isEmpty == false,
                    timestamp: event.timestamp
                )
            } else {
                resetBookPageTurnInput()
            }
        }

        if phase.contains(.cancelled) {
            resetBookPageTurnState()
        } else if endsGesture {
            consumeBookDirectScrollUntilEnd = false
        }
        if endsMomentum {
            resetBookPageTurnState()
        }
        if consumedBookScroll {
            return nil
        }

        let event = scaledContinuousScrollEvent(event, pointerIsOverPDF: pointerIsOverPDF)
        guard shouldLockHorizontalPan else { return event }
        guard pointerIsOverPDF else { return event }

        // Preview-style Option/Command+scroll zoom would scale around the
        // cursor and shift the locked X. Drop it with pinch.
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            return nil
        }

        // Horizontal-dominant or pure-horizontal: discard entirely so PDFKit never pans on X.
        let horizontal = abs(event.scrollingDeltaX)
        let vertical = abs(event.scrollingDeltaY)
        if ScrollWheelHorizontalStripper.isHorizontalOnly(event) || horizontal > vertical {
            return nil
        }
        guard ScrollWheelHorizontalStripper.hasHorizontalComponent(event) else { return event }
        return ScrollWheelHorizontalStripper.verticalOnly(from: event) ?? event
    }

    func scaledContinuousScrollEvent(_ event: NSEvent, pointerIsOverPDF: Bool) -> NSEvent {
        let factor = documentStore.appConfiguration.reader.scrollSpeed
        let mode = targetSession()?.displayMode
        guard factor != 1, pointerIsOverPDF,
              mode == .singlePageContinuous || mode == .twoUpContinuous,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              !event.phase.contains(.cancelled),
              abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
              event.scrollingDeltaY != 0 else { return event }
        guard let copy = event.cgEvent?.copy() else { return event }
        // Use the same factor for direct input and momentum so lifting fingers
        // does not change speed. Preserve the native phase and timing fields.
        // Snapshot every representation before writing: CGEvent setters can
        // update related fields. Write precise point deltas last.
        let fields: [CGEventField] = [
            .scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
            .scrollWheelEventPointDeltaAxis1
        ]
        let values = fields.map { copy.getDoubleValueField($0) * Double(factor) }
        for (field, value) in zip(fields, values) {
            copy.setDoubleValueField(field, value: value)
        }
        return NSEvent(cgEvent: copy)!
    }

    /// Keep PDFKit's wheel-driven page transition out of discrete layouts.
    /// Page changes use the same destination route as J/K; remaining momentum
    /// belongs to the old page and must not move the new one.
    func handleVerticalPageScroll(_ event: NSEvent, pointerIsOverPDF: Bool) -> Bool {
        let phase = event.phase
        let momentum = event.momentumPhase
        let mode = targetSession()?.displayMode
        if phase.contains(.mayBegin) || phase.contains(.began) {
            resetVerticalPageGesture()
            ownsVerticalPageGesture = pointerIsOverPDF && (mode == .singlePage || mode == .twoUp)
                && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        }
        guard ownsVerticalPageGesture, !phase.isEmpty || !momentum.isEmpty else { return false }
        defer {
            if phase.contains(.cancelled) || momentum.contains(.ended) || momentum.contains(.cancelled) {
                resetVerticalPageGesture()
            }
        }
        if didTurnPageInVerticalGesture { return true }
        guard mode == .singlePage || mode == .twoUp,
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            resetVerticalPageGesture()
            return false
        }
        guard abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else { return false }
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.01 else { return true }
        onFocusRequested?()
        if scrollVertically(by: -delta) {
            verticalPageTurnAccumulator = 0
            return true
        }

        // Inertia may finish scrolling within a page, but never starts a turn.
        guard momentum.isEmpty, !phase.contains(.ended), !phase.contains(.cancelled) else { return true }
        if (verticalPageTurnAccumulator < 0) != (delta < 0) {
            verticalPageTurnAccumulator = 0
        }
        verticalPageTurnAccumulator += delta
        guard abs(verticalPageTurnAccumulator) >= 48 else { return true }
        let direction = delta < 0 ? 1 : -1
        let didTurn = turnPage(by: direction)
        if !didTurn { _ = onPageBoundaryRequested(direction) }
        // A boundary navigation can replace the session and reset input state.
        ownsVerticalPageGesture = true
        didTurnPageInVerticalGesture = true
        verticalPageTurnAccumulator = 0
        return true
    }

    func resetVerticalPageGesture() {
        ownsVerticalPageGesture = false
        verticalPageTurnAccumulator = 0
        didTurnPageInVerticalGesture = false
    }

    @discardableResult
    func handleBookScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        hasScrollPhase: Bool,
        isMomentum: Bool,
        timestamp: TimeInterval
    ) -> Bool {
        if hasPreciseScrollingDeltas == false,
           isMomentum == false,
           lastBookPageTurnScrollTimestamp.map({ timestamp - $0 > 0.3 }) == true {
            resetBookPageTurnState()
        }
        if hasScrollPhase, isMomentum, consumeBookMomentumUntilEnd {
            return true
        }
        if hasScrollPhase, isMomentum == false, consumeBookDirectScrollUntilEnd {
            return true
        }

        guard let displayMode = targetSession()?.displayMode,
              displayMode.usesBookLayout else { return false }

        let horizontal = abs(deltaX)
        let vertical = abs(deltaY)
        if hasScrollPhase == false {
            bookScrollAxis = .undecided
        }
        if bookScrollAxis == .undecided, max(horizontal, vertical) > 0.5 {
            if horizontal > vertical * 1.2 {
                bookScrollAxis = .horizontal
            } else if vertical > horizontal * 1.2 {
                bookScrollAxis = .vertical
            }
        }
        guard bookScrollAxis == .horizontal else {
            if hasScrollPhase == false {
                resetBookPageTurnInput()
                bookScrollAxis = .undecided
            }
            return false
        }
        guard horizontal > 0.01 else { return true }

        let direction = deltaX < 0 ? 1 : -1
        guard canTurnBookPageAfterHorizontalPan(direction: direction) else {
            resetBookPageTurnInput()
            return false
        }

        let normalizedDelta = hasPreciseScrollingDeltas ? deltaX : deltaX * 48
        let directionChanged = bookPageTurnScrollAccumulator != 0
            && (bookPageTurnScrollAccumulator < 0) != (normalizedDelta < 0)
        if directionChanged {
            bookPageTurnScrollAccumulator = 0
        }
        lastBookPageTurnScrollTimestamp = timestamp
        bookPageTurnScrollAccumulator += normalizedDelta

        let threshold: CGFloat = 48
        guard abs(bookPageTurnScrollAccumulator) >= threshold else { return true }
        if hasScrollPhase,
           let lastBookPageTurnTimestamp,
           timestamp - lastBookPageTurnTimestamp < 0.18 {
            bookPageTurnScrollAccumulator = 0
            return true
        }
        onFocusRequested?()
        let didTurnLocally = turnPage(by: direction)
        let didCrossDocument = didTurnLocally == false && onPageBoundaryRequested(direction)
        bookPageTurnScrollAccumulator = 0
        if didTurnLocally || didCrossDocument {
            lastBookPageTurnScrollTimestamp = timestamp
            lastBookPageTurnTimestamp = timestamp
            if hasScrollPhase {
                consumeBookMomentumUntilEnd = true
                if displayMode.allowsContinuousBookPageTurn == false || didCrossDocument {
                    consumeBookDirectScrollUntilEnd = true
                }
                if didCrossDocument {
                    bookScrollGestureOwnedByReader = true
                }
            }
        }
        return true
    }

    func canTurnBookPageAfterHorizontalPan(direction: Int) -> Bool {
        guard let clipView = pdfClipView(), let documentView = pdfDocumentView() else { return true }
        let overflowX = max(documentView.frame.width - clipView.bounds.width, 0)
        guard overflowX > 1 else { return true }
        return direction > 0
            ? clipView.bounds.origin.x >= overflowX - 1
            : clipView.bounds.origin.x <= 1
    }

    func resetBookPageTurnInput() {
        bookPageTurnScrollAccumulator = 0
        lastBookPageTurnScrollTimestamp = nil
    }

    func resetBookPageTurnState() {
        resetBookPageTurnInput()
        lastBookPageTurnTimestamp = nil
        bookScrollAxis = .undecided
        bookScrollGestureOwnedByReader = false
        consumeBookDirectScrollUntilEnd = false
        consumeBookMomentumUntilEnd = false
    }

    func rewriteMagnificationEvent(_ event: NSEvent) -> NSEvent? {
        if isAllPagesOverviewActive, event.type == .magnify, let window = event.window,
           window === view.window, let hit = window.contentView?.hitTest(event.locationInWindow),
           hit === overviewGridView || hit.isDescendant(of: overviewGridView) {
            overviewGridView.magnify(with: event)
            return nil
        }
        guard pointerEventIsOverPDFContent(event) else { return event }
        guard shouldLockHorizontalPan == false else { return nil }
        if event.type == .magnify {
            guard let hitView = event.window?.contentView?.hitTest(event.locationInWindow),
                  isPDFCanvas(hitView) else { return event }
            // Consume the event before PDFKit's document view handles it again.
            pdfView.magnify(with: event)
            return nil
        }
        beginUserMagnification()
        return event
    }

    func pointerEventIsOverPDFContent(_ event: NSEvent) -> Bool {
        guard isAllPagesOverviewActive == false,
              pdfContainerView.isHidden == false,
              pdfView.isHidden == false,
              let window = event.window,
              window === view.window,
              let contentView = window.contentView else { return false }
        let point = contentView.superview?.convert(event.locationInWindow, from: nil)
            ?? event.locationInWindow
        guard let hitView = contentView.hitTest(point) else { return false }
        return isPDFCanvas(hitView) || hitView === presentationOverlay
    }

    private func isPDFCanvas(_ hitView: NSView) -> Bool {
        // The editor canvas forwards gestures, but its text view and the
        // floating toolbar handle their own events.
        hitView === pdfView || hitView.isDescendant(of: pdfView) || hitView === pdfEditor
    }

}
