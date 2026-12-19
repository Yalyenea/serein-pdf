import AppKit
import PDFKit

extension ReaderViewController {
    func setAllPagesOverviewActive(_ active: Bool) {
        guard active != isAllPagesOverviewActive else { return }
        guard !active || pdfView.document != nil else { return }

        if active {
            referencePreview.close()
            flushPendingReadingPositionWriteback()
            onOverviewPresentationDidChange?(true)
            overviewSavedLeftSidebar = documentStore.isLeftSidebarVisible(in: windowID)
            overviewSavedRightSidebar = documentStore.isRightSidebarVisible(in: windowID)
            documentStore.setLeftSidebarVisible(false, in: windowID)
            documentStore.setRightSidebarVisible(false, in: windowID)
            overviewManualCellWidth = nil
            lastOverviewLayoutSignature = ""
            overviewGridView.configure(document: pdfView.document)
            overviewGridView.isHidden = false
            pdfContainerView.isHidden = true
            syncReadingFocusAvailability()
            setEmptyStateVisible(false)
            applyOverviewSurfaceAppearance()
            reflowOverviewGrid(force: true)
        } else {
            overviewGridView.isHidden = true
            overviewGridView.releaseDocument()
            pdfContainerView.isHidden = false
            syncReadingFocusAvailability()
            overviewManualCellWidth = nil
            lastOverviewLayoutSignature = ""
            if targetSession()?.isBlank == false {
                setEmptyStateVisible(false)
            } else {
                showDefaultEmptyState()
            }
            if let left = overviewSavedLeftSidebar {
                documentStore.setLeftSidebarVisible(left, in: windowID)
            }
            if let right = overviewSavedRightSidebar {
                documentStore.setRightSidebarVisible(right, in: windowID)
            }
            overviewSavedLeftSidebar = nil
            overviewSavedRightSidebar = nil
            onOverviewPresentationDidChange?(false)
        }
        syncPageCounter()
    }

    @discardableResult
    func toggleAllPagesOverview() -> Bool {
        setAllPagesOverviewActive(!isAllPagesOverviewActive)
        return isAllPagesOverviewActive
    }

    func adjustOverviewZoom(scale: CGFloat) {
        guard isAllPagesOverviewActive else { return }
        let currentWidth = overviewManualCellWidth ?? lastOverviewAppliedCellWidth
        let nextWidth = min(
            max(currentWidth * scale, OverviewGridLayout.defaultMinCellWidth),
            OverviewGridLayout.defaultMaxCellWidth
        )
        overviewManualCellWidth = nextWidth
        lastOverviewLayoutSignature = ""
        reflowOverviewGrid(force: true)
    }

    func reflowOverviewGrid(force: Bool = false) {
        guard isAllPagesOverviewActive else { return }

        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }

        let edge = OverviewGridLayout.defaultEdgeInset
        let spacing = OverviewGridLayout.defaultCellSpacing
        let available = CGSize(
            width: max(bounds.width - edge * 2, 1),
            height: max(bounds.height - edge * 2, 1)
        )
        let pageCount = pdfView.document?.pageCount ?? 0
        let pageAspect = overviewPageAspect()

        let columns: Int
        let cellSize: CGSize

        if let manualWidth = overviewManualCellWidth {
            columns = OverviewGridLayout.columnsForManualWidth(
                pageCount: pageCount,
                availableWidth: available.width,
                cellWidth: manualWidth,
                cellSpacing: spacing
            )
            cellSize = CGSize(width: manualWidth, height: manualWidth * pageAspect)
        } else {
            let layout = OverviewGridLayout.computeFitAll(
                .init(
                    pageCount: pageCount,
                    availableSize: available,
                    pageAspect: pageAspect,
                    cellSpacing: spacing,
                    maxCellWidth: nil
                )
            )
            columns = layout.columns
            cellSize = layout.cellSize
        }

        let signature =
            "\(pageCount)|\(columns)|\(cellSize.width.rounded())|\(cellSize.height.rounded())|\(available.width.rounded())|\(available.height.rounded())"
        guard force || signature != lastOverviewLayoutSignature else { return }
        lastOverviewLayoutSignature = signature
        lastOverviewAppliedCellWidth = cellSize.width

        overviewGridView.configure(document: pdfView.document)
        overviewGridView.applyLayout(
            columns: columns,
            cellSize: cellSize,
            spacing: spacing,
            edgeInset: edge
        )
    }

    func overviewPageAspect() -> CGFloat {
        guard let page = pdfView.document?.page(at: 0) else {
            return OverviewGridLayout.defaultPageAspect
        }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 1 else {
            return OverviewGridLayout.defaultPageAspect
        }
        return max(bounds.height / bounds.width, 0.1)
    }

    func applyOverviewSurfaceAppearance() {
        let isNightModeEnabled = readerState.isNightModeEnabled
        let pageBackground = isNightModeEnabled
            ? NightModeStyle.pageBackgroundColor
            : NightModeStyle.readerBackdropColor
        overviewGridView.applySurfaceBackground(pageBackground)
    }

    func handleOverviewPageSelected(_ pageIndex: Int) {
        guard pdfView.document?.page(at: pageIndex) != nil else { return }
        _ = jumpToPage(pageIndex, recordHistory: true)
        setAllPagesOverviewActive(false)
    }

    var isNightModeEnabled: Bool {
        readerState.isNightModeEnabled
    }

    var isAnnotationModeEnabled: Bool {
        readerState.isAnnotationModeEnabled
    }

    var currentHighlightColor: HighlightColor {
        readerState.highlightColor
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
        guard pointerEventIsOverPDFContent(event) else { return event }
        guard shouldLockHorizontalPan == false else { return nil }
        if event.type == .magnify {
            guard let hitView = event.window?.contentView?.hitTest(event.locationInWindow),
                  hitView === pdfView || hitView.isDescendant(of: pdfView) else { return event }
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
        // The presentation canvas forwards scrolling to the PDF. Its toolbar
        // and other controls above the reader keep their own events.
        return hitView === pdfView || hitView.isDescendant(of: pdfView)
            || hitView === presentationOverlay
    }

}
