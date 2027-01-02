import AppKit
import PDFKit
import QuartzCore

extension ReaderViewController {
    func fitToWidth() {
        guard let session = targetSession(), session.isPDF else { return }
        if pdfView.bounds.width > 0 {
            pendingFitWidthSessionID = nil
        }
        applyFitWidth(for: session)
    }

    /// Keep the current page or spread's text fitted as the reading area changes.
    func fitToTextWidth() {
        guard let session = targetSession() else { return }
        applyFitTextWidth(for: session)
    }

    func applyFitTextWidth(for session: DocumentSession) {
        guard !isAllPagesOverviewActive,
              !presentationOverlay.isPresentationEnabled,
              session.id == displayedSessionID,
              let document = pdfView.document, let clipView = pdfClipView() else { return }
        pendingFitWidthSessionID = nil
        recordFitWidthBounds()
        let pages = spreadPages(for: session, in: document)
        guard let anchorPage = pages.first else { return }
        var textRect = NSRect.null
        for page in pages {
            let pageBounds = page.bounds(for: pdfView.displayBox)
            guard let text = page.string else { return }
            let characters = Array(text.utf16)
            var bounds = NSRect.null
            for index in 0..<min(characters.count, page.numberOfCharacters) {
                if let scalar = UnicodeScalar(characters[index]), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    continue
                }
                let glyph = page.characterBounds(at: index).intersection(pageBounds)
                if !glyph.isEmpty, !glyph.isNull, !glyph.isInfinite {
                    bounds = bounds.union(glyph)
                }
            }
            guard !bounds.isEmpty, !bounds.isNull, !bounds.isInfinite else { return }
            textRect = textRect.union(pdfView.convert(bounds, from: page))
        }
        let viewport = pdfView.convert(clipView.bounds, from: clipView)
        let availableWidth = viewport.width - Self.textFitHorizontalPadding
        guard textRect.width > 0, availableWidth > 0 else { return }
        let textWidth = textRect.width / pdfView.scaleFactor
        func scale(for width: CGFloat) -> CGFloat {
            min(max(width / textWidth, pdfView.minScaleFactor), pdfView.maxScaleFactor)
        }
        let anchor = PDFViewportAnchor(
            center: .clip, page: anchorPage,
            pagePoint: pdfView.convert(NSPoint(x: textRect.midX, y: viewport.midY), to: anchorPage)
        )

        flushPendingReadingPositionWriteback()
        let wasApplying = isApplyingStoreState
        isApplyingStoreState = true
        defer { isApplyingStoreState = wasApplying }
        pendingFitWidthSessionID = nil
        pendingFitHeightSessionID = nil
        applyProgrammaticScale(scale(for: availableWidth), viewportAnchor: anchor)
        // A non-overlay scrollbar can appear only after PDFKit lays out the zoomed page.
        let fittedWidth = clipView.frame.width - Self.textFitHorizontalPadding
        if fittedWidth > 0, abs(fittedWidth - availableWidth) > 0.5 {
            applyProgrammaticScale(scale(for: fittedWidth), viewportAnchor: anchor)
        }
        displayedScaleMode = .fitTextWidth
        documentStore.setScaleMode(.fitTextWidth, scaleFactor: pdfView.scaleFactor, for: session.id)
        // Store notifications are suppressed during the fit; apply its new Lock here.
        if let fittedSession = targetSession() {
            applyHorizontalPanLock(documentStore.effectiveHorizontalPanLock(for: fittedSession))
        }
        // A document restore fits before applying its saved destination. Its
        // temporary viewport must not overwrite that destination in the store.
        if !wasApplying, let position = currentReadingPosition() {
            displayedReadingPosition = position
            documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
        }
    }

    func prepareForChromeSizeChange(animated: Bool = false) {
        guard isViewLoaded, epubReader == nil, !isApplyingStoreState, !isApplyingProgrammaticScale else { return }
        if animated { isAnimatingChromeSizeChange = true }
        if let scroll = pdfScrollView(), scroll.scrollerStyle == .overlay {
            scroll.verticalScroller?.alphaValue = 0
        }
        guard chromeResizeState == nil else { return }
        flushPendingReadingPositionWriteback()
        guard let session = targetSession(), session.scaleMode == .manual || animated,
              session.id == displayedSessionID,
              let clip = pdfClipView(), clip.frame.width > 0,
              let anchor = captureViewportAnchor() else { return }
        chromeResizeState = ChromeResizeState(
            sessionID: session.id, width: clip.frame.width,
            scale: pdfView.scaleFactor, anchor: anchor
        )
    }

    /// A layer transform alone cannot reveal tiles outside PDFKit's current viewport.
    /// Render the wider page area once, then magnify it back to the starting view.
    func prepareChromePreview(forPaneWidth width: CGFloat) {
        guard isAnimatingChromeSizeChange, let state = chromeResizeState,
              let session = targetSession(), session.id == state.sessionID,
              let clip = pdfClipView(), clip.layer != nil else { return }
        let targetWidth = clip.frame.width + width - view.bounds.width
        guard targetWidth > 0, targetWidth < clip.frame.width,
              let scale = chromePreviewScale(for: session, state: state, width: targetWidth),
              scale < pdfView.scaleFactor else { return }
        applyProgrammaticScale(scale, viewportAnchor: state.anchor)
        previewChromeResize(in: clip)
    }

    private func chromePreviewScale(for session: DocumentSession, state: ChromeResizeState,
                                    width: CGFloat) -> CGFloat? {
        let scale: CGFloat
        switch session.scaleMode {
        case .fitHeight:
            scale = state.scale
        case .fitWidth where session.displayMode.usesBookLayout:
            guard let fit = fitWidthScaleFactor(for: session, width: width) else { return nil }
            scale = fit
        case .fitTextWidth:
            let padding = Self.textFitHorizontalPadding
            scale = state.scale * max(1, width - padding) / max(1, state.width - padding)
        case .manual, .fitWidth:
            scale = state.scale * width / state.width
        }
        return min(max(scale, pdfView.minScaleFactor), pdfView.maxScaleFactor)
    }

    /// Scale only the displayed PDF layers until the split settles. Changing
    /// PDFKit's scale on every frame would relayout and persist transient zooms.
    func previewChromeResize(in clip: NSClipView) {
        guard !isApplyingProgrammaticScale, let state = chromeResizeState, state.sessionID == displayedSessionID,
              let session = targetSession(), session.id == state.sessionID,
              state.anchor.page.document === pdfView.document,
              let layer = clip.layer, let document = clip.documentView,
              clip.frame.width > 0, pdfView.scaleFactor > 0,
              let scale = chromePreviewScale(for: session, state: state, width: clip.frame.width) else { return }
        // Keep the page inside the PDFKit viewport as the clip narrows. A stale
        // centering offset can otherwise push the rightmost tile outside it.
        recenterDocumentViewIfNeeded()
        let ratio = scale / pdfView.scaleFactor
        let anchor = clip.convert(pdfView.convert(state.anchor.pagePoint, from: state.anchor.page), from: pdfView)
        let bounds = clip.bounds
        let frame = document.frame
        // Keep the same page point centered, respecting the document edges.
        func offset(anchor: CGFloat, origin: CGFloat, length: CGFloat, viewport: CGFloat) -> CGFloat {
            let remaining = viewport - length * ratio
            let desired = viewport / 2 - (anchor - origin) * ratio
            let start = remaining > 0 ? remaining / 2 : min(0, max(remaining, desired))
            return start - origin * ratio
        }
        var transform = CATransform3DMakeScale(ratio, ratio, 1)
        transform.m41 = offset(anchor: anchor.x - bounds.minX, origin: frame.minX - bounds.minX,
                               length: frame.width, viewport: bounds.width)
        transform.m42 = offset(anchor: anchor.y - bounds.minY, origin: frame.minY - bounds.minY,
                               length: frame.height, viewport: bounds.height)
        if chromePreviewLayer !== layer {
            clearChromePreview()
            chromePreviewLayer = layer
        }
        // PDFKit uses the model transform to choose visible tiles. Keep the preview
        // on the presentation layer so it doesn't discard newly exposed page edges.
        let preview = CABasicAnimation(keyPath: "sublayerTransform")
        preview.fromValue = transform
        preview.speed = 0
        preview.duration = 1
        layer.add(preview, forKey: "chromePreview")
    }

    func clearChromePreview() {
        chromePreviewLayer?.removeAnimation(forKey: "chromePreview")
        chromePreviewLayer = nil
    }

    /// Captures the current viewport-center anchor for a synchronous chrome
    /// change that pairs capture with a reflow on the same call stack.
    func captureChromeAnchor() -> PDFViewportAnchor? {
        guard isViewLoaded, !isApplyingStoreState, !isApplyingProgrammaticScale else { return nil }
        flushPendingReadingPositionWriteback()
        guard let session = targetSession(),
              session.id == displayedSessionID,
              let clip = pdfClipView(), clip.frame.width > 0,
              let anchor = captureViewportAnchor() else { return nil }
        return anchor
    }

    /// Called after split chrome changes so fit modes track the new reader width
    /// instead of leaving the previous scale (which looks like a sidebar overlay).
    func reflowForContainerSizeChange(completesChromeAnimation: Bool = false,
                                      anchor: PDFViewportAnchor? = nil) {
        guard epubReader == nil else { return }
        // Split changes can request a reflow while the outer sidebar is
        // still moving. Preserve its anchor until that animation settles.
        guard !isAnimatingChromeSizeChange || completesChromeAnimation else { return }
        let resizeState = chromeResizeState
        chromeResizeState = nil
        let wasAnimating = isAnimatingChromeSizeChange
        let wasApplying = isApplyingStoreState
        if wasAnimating { isApplyingStoreState = true }
        defer {
            // AppKit can resize the clip without a bounds notification. Compare the
            // next scroll against the settled viewport, not an intermediate animation frame.
            if isViewLoaded { lastObservedPDFClipBounds = pdfClipView()?.bounds }
            isAnimatingChromeSizeChange = false
            isApplyingStoreState = wasApplying
            if wasAnimating {
                syncPageCounter()
                publishViewportPosition()
            }
        }
        guard isViewLoaded else { return }
        view.layoutSubtreeIfNeeded()
        pdfView.layoutSubtreeIfNeeded()
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        guard let session = targetSession(),
              displayedSessionID == session.id,
              pdfView.bounds.width > 0,
              pdfView.bounds.height > 0 else { return }

        switch session.scaleMode {
        case .fitTextWidth:
            applyFitTextWidth(for: session)
        case .fitWidth:
            pendingFitWidthSessionID = nil
            // Invalidate so applyFitWidth always recomputes against the settled clip.
            lastAppliedFitBoundsWidth = -1
            applyFitWidth(for: session)
        case .fitHeight:
            pendingFitHeightSessionID = nil
            lastAppliedFitBoundsHeight = -1
            applyFitHeight(for: session)
        case .manual:
            if let resizeState, resizeState.sessionID == session.id,
               let clip = pdfClipView(),
               wasAnimating || abs(clip.frame.width - resizeState.width) > 0.5 {
                let scale = min(max(resizeState.scale * clip.frame.width / resizeState.width,
                                    pdfView.minScaleFactor), pdfView.maxScaleFactor)
                let wasApplying = isApplyingStoreState
                isApplyingStoreState = true
                applyProgrammaticScale(scale, viewportAnchor: resizeState.anchor)
                documentStore.setScaleMode(.manual, scaleFactor: pdfView.scaleFactor, for: session.id)
                if let position = currentReadingPosition() {
                    displayedReadingPosition = position
                    documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
                }
                isApplyingStoreState = wasApplying
            }
        }
        if wasAnimating, session.scaleMode != .manual,
           let resizeState, resizeState.sessionID == session.id {
            applyProgrammaticScale(pdfView.scaleFactor, viewportAnchor: resizeState.anchor)
            if let position = currentReadingPosition() {
                displayedReadingPosition = position
                documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
            }
        }
        if let anchor {
            let wasApplying = isApplyingStoreState
            isApplyingStoreState = true
            applyProgrammaticScale(pdfView.scaleFactor, viewportAnchor: anchor)
            if let position = currentReadingPosition() {
                displayedReadingPosition = position
                documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
            }
            isApplyingStoreState = wasApplying
        }
        recenterDocumentViewIfNeeded()
    }

    func fitToHeight() {
        guard let session = targetSession() else { return }
        if pdfView.bounds.height > 0 {
            pendingFitHeightSessionID = nil
            lastAppliedFitBoundsHeight = pdfView.bounds.height
        }
        applyFitHeight(for: session)
    }

    func fitToPage() {
        guard let session = targetSession(),
              let scaleFactor = fitPageScaleFactor() else { return }
        pendingFitWidthSessionID = nil
        pendingFitHeightSessionID = nil
        lastAppliedFitBoundsWidth = 0
        lastAppliedFitBoundsHeight = 0
        applyProgrammaticScale(scaleFactor, preserveViewportCenter: false)
        displayedScaleMode = .manual
        documentStore.setScaleMode(.manual, scaleFactor: scaleFactor, for: session.id)
    }

    func zoomIn() {
        if let epubReader { epubReader.zoom(by: 1.1); return }
        if isAllPagesOverviewActive {
            adjustOverviewZoom(scale: 1.1)
            return
        }
        applyManualZoom(min(pdfView.scaleFactor * 1.1, pdfView.maxScaleFactor))
    }

    func zoomOut() {
        if let epubReader { epubReader.zoom(by: 1 / 1.1); return }
        if isAllPagesOverviewActive {
            adjustOverviewZoom(scale: 1 / 1.1)
            return
        }
        applyManualZoom(max(pdfView.scaleFactor / 1.1, pdfView.minScaleFactor))
    }

    private func applyManualZoom(_ scale: CGFloat) {
        guard let session = targetSession(), session.id == displayedSessionID else { return }
        applyProgrammaticScale(scale, preserveViewportCenter: true)
        displayedScaleMode = .manual
        // At a page edge PDFKit can clamp the zoom without a final scroll notification.
        if let position = currentReadingPosition() {
            displayedReadingPosition = position
            pendingReadingPositionWriteback = PendingReadingPositionWriteback(
                sessionID: session.id, position: position, scaleFactor: pdfView.scaleFactor
            )
        }
        flushPendingReadingPositionWriteback()
        documentStore.setScaleMode(.manual, scaleFactor: pdfView.scaleFactor, for: session.id)
    }

    func applyDisplayModeIfNeeded(_ session: DocumentSession) -> Bool {
        guard displayedDisplayMode != session.displayMode else { return false }

        resetBookPageTurnState()
        markPDFPrivateViewTreeDirty()
        resetVerticalPageGesture()
        if session.displayMode.usesBookLayout, isHorizontalPanLocked {
            applyHorizontalPanLock(false)
        }
        pdfView.displayDirection = session.displayMode.displayDirection
        pdfView.displaysAsBook = session.displayMode.displaysAsBook
        pdfView.displayMode = session.displayMode.pdfDisplayMode
        displayedDisplayMode = session.displayMode
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        recenterDocumentViewIfNeeded()
        return true
    }

    func applyScaleIfNeeded(_ session: DocumentSession) {
        switch session.scaleMode {
        case .fitTextWidth:
            if displayedScaleMode != .fitTextWidth {
                applyProgrammaticScale(session.zoomScale)
            }
            if pdfView.bounds.width > 0 {
                applyFitTextWidth(for: session)
            } else {
                pendingFitWidthSessionID = session.id
            }
        case .fitHeight:
            if pdfView.bounds.height > 0 {
                pendingFitHeightSessionID = nil
                lastAppliedFitBoundsHeight = pdfView.bounds.height
                applyFitHeight(for: session)
            } else {
                pendingFitHeightSessionID = session.id
            }
        case .fitWidth:
            if pdfView.bounds.width > 0 {
                pendingFitWidthSessionID = nil
                lastAppliedFitBoundsWidth = pdfView.bounds.width
                applyFitWidth(for: session)
            } else {
                pendingFitWidthSessionID = session.id
            }
        case .manual:
            pendingFitWidthSessionID = nil
            pendingFitHeightSessionID = nil
            lastAppliedFitBoundsWidth = 0
            lastAppliedFitBoundsHeight = 0
            guard displayedScaleMode != .manual || abs(pdfView.scaleFactor - session.zoomScale) > 0.001 else { return }
            applyProgrammaticScale(
                session.zoomScale,
                preserveViewportCenter: displayedSessionID == session.id
            )
        }

        displayedScaleMode = session.scaleMode
    }

    func applyReadingPositionIfNeeded(_ readingPosition: ReadingPosition, force: Bool) {
        guard force || displayedReadingPosition != readingPosition else { return }
        guard let document = pdfView.document,
              let page = document.page(at: readingPosition.pageIndex) else { return }

        applyProgrammaticDestination(
            page: page,
            point: readingPosition.point,
            storePosition: readingPosition
        )
    }

    func clampedReadingPosition(
        _ readingPosition: ReadingPosition,
        in document: PDFDocument
    ) -> ReadingPosition? {
        guard document.pageCount > 0 else { return nil }
        let pageIndex = min(max(readingPosition.pageIndex, 0), document.pageCount - 1)
        guard let page = document.page(at: pageIndex) else { return nil }
        if pageIndex == readingPosition.pageIndex {
            return ReadingPosition(pageIndex: pageIndex, point: readingPosition.point)
        }
        return .pageTop(
            pageIndex: pageIndex,
            pageBounds: page.bounds(for: pdfView.displayBox)
        )
    }

    func liveReadingPositionForReload() -> ReadingPosition? {
        guard let document = pdfView.document,
              let page = pdfView.currentPage else { return currentReadingPosition() }
        let pageIndex = document.index(for: page)
        guard document.pageCount > 0, (0..<document.pageCount).contains(pageIndex) else {
            return currentReadingPosition()
        }
        if let position = currentReadingPosition(),
           let session = targetSession(),
           positionBelongsToCurrentSpread(
               position,
               currentPageIndex: pageIndex,
               session: session,
               document: document
           ) {
            return position
        }
        let bounds = page.bounds(for: pdfView.displayBox)
        return ReadingPosition(
            pageIndex: pageIndex,
            point: NSPoint(x: bounds.minX, y: bounds.maxY)
        )
    }

    func applyFitWidth(for session: DocumentSession) {
        guard let scaleFactor = fitWidthScaleFactor(for: session) else {
            pendingFitWidthSessionID = session.id
            displayedScaleMode = .fitWidth
            documentStore.setScaleMode(.fitWidth, scaleFactor: session.zoomScale, for: session.id)
            return
        }
        guard shouldApplyFitWidth(scaleFactor, for: session) else {
            recordFitWidthBounds()
            displayedScaleMode = .fitWidth
            documentStore.setScaleMode(.fitWidth, scaleFactor: scaleFactor, for: session.id)
            return
        }
        applyProgrammaticScale(scaleFactor, preserveViewportCenter: true)
        recordFitWidthBounds()
        displayedScaleMode = .fitWidth
        documentStore.setScaleMode(.fitWidth, scaleFactor: scaleFactor, for: session.id)
    }

    func recordFitWidthBounds() {
        lastAppliedFitBoundsWidth = pdfView.bounds.width
        lastAppliedFitBoundsHeight = pdfView.bounds.height
    }

    func applyFitHeight(for session: DocumentSession) {
        guard let scaleFactor = fitHeightScaleFactor(for: session) else {
            pendingFitHeightSessionID = session.id
            displayedScaleMode = .fitHeight
            documentStore.setScaleMode(.fitHeight, scaleFactor: session.zoomScale, for: session.id)
            return
        }
        applyProgrammaticScale(scaleFactor, preserveViewportCenter: true)
        lastAppliedFitBoundsHeight = pdfView.bounds.height
        displayedScaleMode = .fitHeight
        documentStore.setScaleMode(.fitHeight, scaleFactor: scaleFactor, for: session.id)
    }

    func shouldApplyFitWidth(_ targetScaleFactor: CGFloat, for session: DocumentSession) -> Bool {
        guard displayedSessionID == session.id, displayedScaleMode == .fitWidth else { return true }

        // Avoid re-running viewport-anchor restoration on plain reading-position
        // updates when the fit-width target scale is already in effect.
        return abs(pdfView.scaleFactor - targetScaleFactor) > 0.001
    }

    func applyProgrammaticScale(
        _ scaleFactor: CGFloat,
        preserveViewportCenter: Bool = false,
        viewportAnchor: PDFViewportAnchor? = nil
    ) {
        let viewportAnchor = viewportAnchor ?? (preserveViewportCenter ? captureViewportAnchor() : nil)
        isApplyingProgrammaticScale = true
        // Explicit zoom may reposition the viewport; lock the resulting X afterward.
        syncHorizontalPanLockConstraint()
        defer {
            isApplyingProgrammaticScale = false
            syncHorizontalPanLockConstraint()
        }
        pdfView.scaleFactor = scaleFactor
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        syncPDFMarginBackgroundAfterPDFKitLayout()
        recenterDocumentViewIfNeeded()
        if let viewportAnchor {
            // PDFKit may reshuffle frames after the first scroll; one settle pass.
            restoreViewportAnchor(viewportAnchor)
            pdfView.layoutDocumentView()
            pdfView.layoutSubtreeIfNeeded()
            recenterDocumentViewIfNeeded()
            restoreViewportAnchor(viewportAnchor)
        }
    }

    func fitWidthScaleFactor(for session: DocumentSession, width: CGFloat? = nil) -> CGFloat? {
        guard let document = pdfView.document else { return nil }
        let pages = spreadPages(for: session, in: document)
        guard let leadPage = pages.first else { return nil }
        if session.displayMode.usesBookLayout {
            return bookSpreadScaleFactor(for: pages, width: width)
        }

        let currentScale = max(pdfView.scaleFactor, 0.001)
        let normalizedRowWidth = pdfView.rowSize(for: leadPage).width / currentScale
        guard normalizedRowWidth > 0 else { return nil }

        let availableWidth = max(width ?? pdfClipView()?.frame.width ?? pdfView.bounds.width, 1)
        let unclamped = availableWidth / normalizedRowWidth
        return min(max(unclamped, pdfView.minScaleFactor), pdfView.maxScaleFactor)
    }

    func bookSpreadScaleFactor(for pages: [PDFPage], width: CGFloat? = nil) -> CGFloat? {
        let pageSizes = pages.map { $0.bounds(for: pdfView.displayBox).size }
        guard let firstSize = pageSizes.first,
              firstSize.width > 0,
              firstSize.height > 0 else { return nil }

        let spreadWidth: CGFloat
        let spreadHeight: CGFloat
        if pageSizes.count == 1 {
            // Reserve the missing slot for the cover and an unpaired final page.
            spreadWidth = firstSize.width * 2 + Self.bookSpreadGap
            spreadHeight = firstSize.height
        } else {
            spreadWidth = pageSizes.reduce(0) { $0 + $1.width } + Self.bookSpreadGap
            spreadHeight = pageSizes.map(\.height).max() ?? firstSize.height
        }
        guard spreadWidth > 0, spreadHeight > 0 else { return nil }

        let clipFrame = pdfClipView()?.frame ?? pdfView.bounds
        let availableWidth = max((width ?? clipFrame.width) - Self.bookFitHorizontalInset * 2, 1)
        let availableHeight = max(clipFrame.height - Self.bookFitVerticalInset * 2, 1)
        let unclamped = min(
            availableWidth / spreadWidth,
            availableHeight / spreadHeight
        )
        return min(max(unclamped, pdfView.minScaleFactor), pdfView.maxScaleFactor)
    }

    func fitHeightScaleFactor(for session: DocumentSession) -> CGFloat? {
        guard let document = pdfView.document else { return nil }
        let pages = spreadPages(for: session, in: document)
        guard let leadPage = pages.first else { return nil }
        let currentScale = max(pdfView.scaleFactor, 0.001)
        let normalizedRowHeight = pdfView.rowSize(for: leadPage).height / currentScale
        guard normalizedRowHeight > 0 else { return nil }

        let availableHeight = max(pdfClipView()?.frame.height ?? pdfView.bounds.height, 1)
        let unclamped = availableHeight / normalizedRowHeight
        return min(max(unclamped, pdfView.minScaleFactor), pdfView.maxScaleFactor)
    }

    func fitPageScaleFactor() -> CGFloat? {
        guard let page = pdfView.currentPage ?? pdfView.document?.page(at: 0) else { return nil }
        let currentScale = max(pdfView.scaleFactor, 0.001)
        let normalizedRowSize = NSSize(
            width: pdfView.rowSize(for: page).width / currentScale,
            height: pdfView.rowSize(for: page).height / currentScale
        )
        guard normalizedRowSize.width > 0, normalizedRowSize.height > 0 else { return nil }

        let clipFrame = pdfClipView()?.frame ?? pdfView.bounds
        let availableWidth = max(clipFrame.width, 1)
        let availableHeight = max(clipFrame.height, 1)
        let unclamped = min(
            availableWidth / normalizedRowSize.width,
            availableHeight / normalizedRowSize.height
        )
        return min(max(unclamped, pdfView.minScaleFactor), pdfView.maxScaleFactor)
    }

    func spreadPages(for session: DocumentSession, in document: PDFDocument) -> [PDFPage] {
        guard session.displayMode.usesTwoUpLayout else {
            guard let page = document.page(at: session.currentPageIndex) else { return [] }
            return [page]
        }

        let startIndex = normalizedSpreadLead(
            session.currentPageIndex,
            pageCount: document.pageCount,
            displayMode: session.displayMode
        )
        let firstPage = document.page(at: startIndex)
        let secondPage = session.displayMode.usesBookLayout && startIndex == 0
            ? nil
            : document.page(at: startIndex + 1)
        return [firstPage, secondPage].compactMap { $0 }
    }

    func currentReadingPosition() -> ReadingPosition? {
        if let visiblePosition = visibleReadingPosition() {
            return visiblePosition
        }

        if let destination = pdfView.currentDestination,
           let page = destination.page,
           let document = pdfView.document {
            return ReadingPosition(
                pageIndex: document.index(for: page),
                point: destination.point
            )
        }

        guard let page = pdfView.currentPage,
              let document = pdfView.document else { return nil }
        return .pageTop(
            pageIndex: document.index(for: page),
            pageBounds: page.bounds(for: pdfView.displayBox)
        )
    }

    func positionStatusBar(avoiding rail: NSRect, in panel: NSView) {
        toolbarOutlineRail = rail.isEmpty ? .zero : pdfContainerView.convert(rail, from: panel)
        pdfContainerView.positionStatusBar(avoiding: toolbarOutlineRail)
        layoutPDFTools()
    }

    func setPaneNumber(
        _ number: Int?,
        totalPanes: Int = 1,
        focused: Bool,
        isZoomed: Bool = false,
        dragPayload: PaneDragPayload? = nil
    ) {
        if isFocusedReader != focused {
            isFocusedReader = focused
            if !focused {
                annotationInteraction.dismissColorTools()
                endPDFEditing()
            }
            updateHighlightModeIndicator()
            syncPDFTools()
        }
        pdfContainerView.setPaneNumber(
            number,
            totalPanes: totalPanes,
            focused: focused,
            isZoomed: isZoomed,
            dragPayload: dragPayload
        )
    }

    func syncPageCounter() {
        let counter = pdfContainerView.pageCounterView
        if let epubReader {
            counter.update(pageIndex: epubReader.position.chapter, pageCount: epubReader.chapterCount,
                           displayMode: .singlePage, isChapter: true)
            pdfContainerView.setStatusBarAllowed(true, showsPageCounter: documentStore.appConfiguration.reader.showPageCounter && epubReader.chapterCount > 0)
            return
        }
        guard let document = pdfView.document,
              let session = targetSession(),
              session.id == displayedSessionID,
              !session.isBlank else {
            counter.update(pageIndex: 0, pageCount: 0, displayMode: .singlePage)
            pdfContainerView.setStatusBarAllowed(false, showsPageCounter: false)
            return
        }
        let statusAllowed = !isAllPagesOverviewActive && !presentationOverlay.isPresentationEnabled && !pdfView.isHidden
        let showPages = documentStore.appConfiguration.reader.showPageCounter
        let index = pdfView.currentPage.map { document.index(for: $0) } ?? session.currentPageIndex
        counter.update(pageIndex: index, pageCount: document.pageCount, displayMode: session.displayMode)
        pdfContainerView.setStatusBarAllowed(statusAllowed, showsPageCounter: showPages)
        updatePanLockIndicator()
    }

    func publishViewportPosition(force: Bool = false) {
        guard !isAnimatingChromeSizeChange,
              let sessionID = displayedSessionID,
              pdfView.document != nil,
              let position = currentReadingPosition() else { return }
        if !force, let previous = lastPublishedViewport,
           previous.sessionID == sessionID, previous.position == position { return }
        lastPublishedViewport = (sessionID, position)
        NotificationCenter.default.post(
            name: .readerViewportDidChange,
            object: pdfView,
            userInfo: ["position": position, "sessionID": sessionID]
        )
    }

    func visibleReadingPosition() -> ReadingPosition? {
        guard let clipView = pdfClipView(),
              let document = pdfView.document,
              clipView.bounds.width > 0,
              clipView.bounds.height > 0 else { return nil }

        let visibleTopLeadingInClip = NSPoint(
            x: clipView.bounds.minX + 1,
            y: clipView.isFlipped ? clipView.bounds.minY + 1 : clipView.bounds.maxY - 1
        )
        let visibleTopLeadingInPDF = pdfView.convert(visibleTopLeadingInClip, from: clipView)
        guard let page = pdfView.page(for: visibleTopLeadingInPDF, nearest: true) else { return nil }
        let pointOnPage = pdfView.convert(visibleTopLeadingInPDF, to: page)
        return ReadingPosition(pageIndex: document.index(for: page), point: pointOnPage)
    }

    @discardableResult
    func scrollByViewportFraction(_ fraction: CGFloat) -> Bool {
        guard isAllPagesOverviewActive == false,
              let clipView = pdfClipView() else { return false }

        // PDFKit layout can nudge the clip by a point at a scroll boundary, so
        // movement is measured from the viewport the user was looking at.
        let visibleOriginY = clipView.bounds.origin.y
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        syncPDFMarginBackgroundAfterPDFKitLayout()
        return scrollVertically(by: clipView.bounds.height * fraction, fromOriginY: visibleOriginY)
    }

    func scrollVertically(by delta: CGFloat, fromOriginY originY: CGFloat? = nil) -> Bool {
        guard let scrollView = pdfScrollView(), let clipView = pdfClipView() else { return false }
        let originY = originY ?? clipView.bounds.origin.y
        var targetBounds = clipView.bounds
        targetBounds.origin.y = originY + delta
        targetBounds = clipView.constrainBoundsRect(targetBounds)
        let moved = abs(targetBounds.origin.y - originY) > 0.5
        if moved == false { targetBounds.origin.y = originY }
        if abs(targetBounds.origin.y - clipView.bounds.origin.y) > 0.001 {
            clipView.scroll(to: targetBounds.origin)
            scrollView.reflectScrolledClipView(clipView)
        }
        return moved
    }

    func targetSession() -> DocumentSession? {
        guard let targetSessionID else { return nil }
        return documentStore.session(for: targetSessionID)
    }

    func pdfScrollView() -> NSScrollView? {
        if let cachedPDFScrollView, cachedPDFScrollView.superview != nil {
            return cachedPDFScrollView
        }
        let scrollView = pdfView.subviews.first { $0 is NSScrollView } as? NSScrollView
        cachedPDFScrollView = scrollView
        return scrollView
    }

    func pdfScrollBackgroundViews() -> [NSView] {
        guard let scrollView = pdfScrollView() else { return [] }
        let documentView = pdfDocumentView()
        var matches: [NSView] = []
        var pending = scrollView.subviews
        while let view = pending.popLast() {
            if String(describing: type(of: view)).contains("ContentBackgroundView") {
                matches.append(view)
            }
            // Background tiles live in scroll chrome. Excluding PDFKit's
            // document subtree makes this walk tiny and independent of pages.
            guard view !== documentView else { continue }
            pending.append(contentsOf: view.subviews.filter { $0 !== documentView })
        }
        cachedPDFScrollBackgroundViews = matches
        return matches
    }

    func configurePDFScrollBehaviorIfNeeded() {
        guard let scrollView = pdfScrollView() else { return }
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.usesPredominantAxisScrolling = true
        installReaderClipViewIfNeeded(in: scrollView)
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        if observedPDFClipView !== clipView {
            if let observedPDFClipView {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSView.boundsDidChangeNotification,
                    object: observedPDFClipView
                )
            }
            observedPDFClipView = clipView
            lastObservedPDFClipBounds = clipView.bounds
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handlePDFClipViewBoundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }
        syncHorizontalPanLockConstraint()
        syncPDFMarginBackgroundAfterPDFKitLayout()
    }

    func installReaderClipViewIfNeeded(in scrollView: NSScrollView) {
        if scrollView.contentView is PDFReaderClipView { return }

        let previousClip = scrollView.contentView
        let previousBounds = previousClip.bounds
        let documentView = previousClip.documentView
        let replacement = PDFReaderClipView(frame: previousClip.frame)
        replacement.pdfView = pdfView
        replacement.onResize = { [weak self] clip in
            guard let self, self.isAnimatingChromeSizeChange else { return }
            self.previewChromeResize(in: clip)
        }
        replacement.drawsBackground = previousClip.drawsBackground
        replacement.backgroundColor = previousClip.backgroundColor
        replacement.postsBoundsChangedNotifications = true
        scrollView.contentView = replacement
        if let documentView {
            scrollView.documentView = documentView
        }
        // PDFKit expresses zoom through the clip's frame-to-bounds transform.
        // Replacing the clip must retain both that scale and the scroll origin.
        replacement.bounds = previousBounds
        markPDFPrivateViewTreeDirty(resetRoots: true)
    }

    func syncHorizontalPanLockConstraint() {
        guard let clipView = pdfClipView() as? PDFReaderClipView else { return }
        guard shouldLockHorizontalPan, !isApplyingProgrammaticScale,
              let documentView = pdfDocumentView() else {
            clipView.forcedOriginX = nil
            return
        }

        let overflowX = max(documentView.frame.width - clipView.bounds.width, 0)
        let currentOriginX = clipView.forcedOriginX ?? clipView.bounds.origin.x
        let clampedX = min(max(currentOriginX, 0), overflowX)
        // Ignore subpixel overflow flicker from PDFKit layout so the locked
        // X does not chatter by a fraction of a point.
        if clipView.forcedOriginX == nil || abs(clampedX - currentOriginX) > 0.5 {
            clipView.forcedOriginX = clampedX
        }
    }

    @objc
    func handlePDFClipViewBoundsDidChange(_ notification: Notification) {
        pdfEditor?.refreshGeometry()
        annotationInteraction.scheduleOverlayRefresh()
        presentationOverlay.refreshGeometry()
        guard let clipView = notification.object as? NSClipView else { return }
        referencePreview.dismissUnlessPinned()
        annotationInteraction.clearPreview()
        let previousBounds = lastObservedPDFClipBounds
        lastObservedPDFClipBounds = clipView.bounds
        guard isApplyingScrollClamp == false, !isAnimatingChromeSizeChange else { return }
        recenterDocumentViewIfNeeded()
        pdfContainerView.readingFocusOverlay.refreshFocusGeometry()

        guard let previousBounds,
              abs(previousBounds.width - clipView.bounds.width) <= 0.5,
              abs(previousBounds.height - clipView.bounds.height) <= 0.5 else { return }
        let scrolledVertically = abs(previousBounds.minY - clipView.bounds.minY) > 0.5
        // Restoring at the end of the resize would expose AppKit's pending scroll flash.
        if scrolledVertically, !isApplyingProgrammaticScale, !isApplyingStoreState,
           let scroller = clipView.enclosingScrollView?.verticalScroller, scroller.alphaValue == 0 {
            scroller.alphaValue = 1
        }
        guard isApplyingStoreState == false,
              isNavigatingHistory == false,
              scrolledVertically || abs(previousBounds.minX - clipView.bounds.minX) > 0.5,
              let session = targetSession(),
              session.id == displayedSessionID,
              let currentPage = pdfView.currentPage,
              let document = pdfView.document,
              let position = currentReadingPosition() else { return }
        guard positionBelongsToCurrentSpread(
            position,
            currentPageIndex: document.index(for: currentPage),
            session: session,
            document: document
        ) else { return }
        displayedReadingPosition = position
        publishViewportPosition()
        scheduleReadingPositionWriteback(
            position,
            scaleFactor: pdfView.scaleFactor,
            for: session.id
        )
        // Navigation history reflects the live viewport immediately even though
        // persistence is trailing-throttled.
        completeExternalNavigation(
            target: NavigationHistoryEntry(sessionID: session.id, position: position)
        )
    }

    func scheduleReadingPositionWriteback(
        _ position: ReadingPosition,
        scaleFactor: CGFloat,
        for sessionID: UUID
    ) {
        pendingReadingPositionWriteback = PendingReadingPositionWriteback(
            sessionID: sessionID,
            position: position,
            scaleFactor: scaleFactor
        )
        readingPositionWritebackWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flushPendingReadingPositionWriteback()
            }
        }
        readingPositionWritebackWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.readingPositionWritebackDelay,
            execute: workItem
        )
    }

    func flushPendingReadingPositionWriteback() {
        readingPositionWritebackWorkItem?.cancel()
        readingPositionWritebackWorkItem = nil
        guard let pending = pendingReadingPositionWriteback else { return }
        pendingReadingPositionWriteback = nil
        guard documentStore.session(for: pending.sessionID) != nil else { return }
        let wasApplyingStoreState = isApplyingStoreState
        isApplyingStoreState = true
        documentStore.updateReadingPosition(
            pending.position,
            scaleFactor: pending.scaleFactor,
            for: pending.sessionID
        )
        isApplyingStoreState = wasApplyingStoreState
        completeExternalNavigation(
            target: NavigationHistoryEntry(
                sessionID: pending.sessionID,
                position: pending.position
            )
        )
    }

    func positionBelongsToCurrentSpread(
        _ position: ReadingPosition,
        currentPageIndex: Int,
        session: DocumentSession,
        document: PDFDocument
    ) -> Bool {
        // Continuous layouts can show the end of the previous page/spread at
        // the top while PDFKit's currentPage follows the viewport's midline.
        // That top anchor is a valid reading position and must be saved.
        if usesContinuousScrolling { return true }
        guard session.displayMode.usesTwoUpLayout else {
            return position.pageIndex == currentPageIndex
        }
        return normalizedSpreadLead(
            position.pageIndex,
            pageCount: document.pageCount,
            displayMode: session.displayMode
        ) == normalizedSpreadLead(
            currentPageIndex,
            pageCount: document.pageCount,
            displayMode: session.displayMode
        )
    }

    func pdfClipView() -> NSClipView? {
        pdfScrollView()?.contentView
    }

    func pdfDocumentView() -> NSView? {
        let documentView = pdfClipView()?.documentView
        if cachedPDFDocumentView !== documentView {
            cachedPDFDocumentView = documentView
            needsPDFPrivateViewDiscovery = true
            lastThemeFilterSignature = nil
        }
        return documentView
    }

    func pdfPageViews() -> [NSView] {
        discoverPDFPrivateViewsIfNeeded()
        return cachedPDFPageViews
    }

    func discoverPDFPrivateViewsIfNeeded() {
        guard needsPDFPrivateViewDiscovery else { return }
        needsPDFPrivateViewDiscovery = false

        cachedPDFScrollBackgroundViews.removeAll(keepingCapacity: true)
        cachedPDFPageViews.removeAll(keepingCapacity: true)
        guard let scrollView = pdfScrollView() else {
            pdfPrivateViewGeneration += 1
            return
        }

        var pending = scrollView.subviews
        while let view = pending.popLast() {
            let typeName = String(describing: type(of: view))
            if typeName.contains("ContentBackgroundView") {
                cachedPDFScrollBackgroundViews.append(view)
            }
            if typeName.contains("PDFPageView") {
                cachedPDFPageViews.append(view)
            }
            pending.append(contentsOf: view.subviews)
        }
        pdfPrivateViewGeneration += 1
    }

    func markPDFPrivateViewTreeDirty(resetRoots: Bool = false) {
        needsPDFPrivateViewDiscovery = true
        pdfPrivateViewDiscoveryPassesRemaining = 2
        cachedPDFScrollBackgroundViews.removeAll(keepingCapacity: true)
        cachedPDFPageViews.removeAll(keepingCapacity: true)
        lastThemeFilterSignature = nil
        if resetRoots {
            cachedPDFScrollView = nil
            cachedPDFDocumentView = nil
        }
    }

    func syncPDFMarginBackground() {
        let appearance = view.effectiveAppearance
        discoverPDFPrivateViewsIfNeeded()
        appearance.performAsCurrentDrawingAppearance {
            let backgroundColor = NightModeStyle.pageBackgroundColor.usingColorSpace(.sRGB)
                ?? NightModeStyle.pageBackgroundColor

            if let scrollView = pdfScrollView() {
                // PDFKit re-enables the scroller during layout. Keep horizontal panning
                // available and leave space-consuming system scrollbars usable.
                scrollView.horizontalScroller?.alphaValue = scrollView.scrollerStyle == .overlay ? 0 : 1
                if scrollView.scrollerStyle == .legacy { scrollView.verticalScroller?.alphaValue = 1 }
                scrollView.wantsLayer = true
                scrollView.drawsBackground = false
                scrollView.backgroundColor = backgroundColor
                scrollView.layer?.backgroundColor = NSColor.clear.cgColor
            }

            for backgroundView in pdfScrollBackgroundViews() {
                backgroundView.isHidden = true
                backgroundView.wantsLayer = true
                backgroundView.layer?.backgroundColor = NSColor.clear.cgColor
            }

            if let clipView = pdfClipView() {
                clipView.wantsLayer = true
                clipView.drawsBackground = false
                clipView.backgroundColor = backgroundColor
                clipView.layer?.backgroundColor = NSColor.clear.cgColor
            }

            if let documentView = pdfDocumentView() {
                documentView.wantsLayer = true
                documentView.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    func syncPDFMarginBackgroundAfterPDFKitLayout() {
        if pdfPrivateViewDiscoveryPassesRemaining > 0 {
            pdfPrivateViewDiscoveryPassesRemaining -= 1
            needsPDFPrivateViewDiscovery = true
        }
        syncPDFMarginBackground()
        schedulePDFLayoutMaintenance()
    }

    func schedulePDFLayoutMaintenance() {
        guard isPDFLayoutMaintenanceScheduled == false else { return }
        isPDFLayoutMaintenanceScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPDFLayoutMaintenanceScheduled = false
            self.applyThemeFilter()
            self.pdfContainerView.readingFocusOverlay.refreshFocusGeometry()
            self.presentationOverlay.refreshGeometry()
            self.scheduleDocumentRecentering()
            self.syncPDFMarginBackground()
        }
    }

    func recenterDocumentViewIfNeeded() {
        guard let scrollView = pdfScrollView(),
              let clipView = pdfClipView(),
              let documentView = pdfDocumentView() else { return }

        // Horizontal: center whenever the document is narrower than the viewport.
        // Vertical: center single pages and Book spreads whenever they fit.
        let isSinglePage = displayedDisplayMode == .singlePage
        let centersBookSpread = displayedDisplayMode?.usesBookLayout == true
        let centersVertically = isSinglePage || centersBookSpread
        let fitsHorizontally = documentView.frame.width <= clipView.bounds.width + 0.5
        let fitsVertically = centersVertically
            && documentView.frame.height <= clipView.bounds.height + 0.5
        let bookChromeOffset: CGFloat
        if centersBookSpread, let window = view.window {
            let standardContentHeight = window.contentRect(forFrameRect: window.frame).height
            bookChromeOffset = max(window.frame.height - standardContentHeight, 0) * 0.5
        } else {
            bookChromeOffset = 0
        }
        let targetMinX = fitsHorizontally
            ? (clipView.bounds.width - documentView.frame.width) * 0.5
            : 0
        // Oversized single-page docs stay top-aligned (origin Y = 0); continuous
        // modes leave PDFKit's Y alone so vertical scrolling is undisturbed.
        let targetMinY: CGFloat
        if fitsVertically {
            targetMinY = (clipView.bounds.height - documentView.frame.height) * 0.5
                - bookChromeOffset
        } else if centersVertically {
            targetMinY = 0
        } else {
            targetMinY = documentView.frame.minY
        }

        var frame = documentView.frame
        var shouldUpdateFrame = false
        if abs(frame.minX - targetMinX) > 0.5 {
            frame.origin.x = targetMinX
            shouldUpdateFrame = true
        }
        if centersVertically, abs(frame.minY - targetMinY) > 0.5 {
            frame.origin.y = targetMinY
            shouldUpdateFrame = true
        }
        if shouldUpdateFrame {
            documentView.frame = frame
        }
        // Keep forced X in sync with current geometry before any clamp scroll.
        syncHorizontalPanLockConstraint()

        var targetOrigin = clipView.bounds.origin
        if fitsHorizontally {
            targetOrigin.x = 0
        } else if shouldLockHorizontalPan,
                  let forcedOriginX = (clipView as? PDFReaderClipView)?.forcedOriginX {
            targetOrigin.x = forcedOriginX
        }
        if fitsVertically {
            targetOrigin.y = 0
        }
        let clampThreshold: CGFloat = shouldLockHorizontalPan ? 0.01 : 0.5
        let targetBounds = clipView.constrainBoundsRect(NSRect(origin: targetOrigin, size: clipView.bounds.size))
        guard abs(targetBounds.origin.x - clipView.bounds.origin.x) > clampThreshold ||
                abs(targetBounds.origin.y - clipView.bounds.origin.y) > clampThreshold else { return }

        isApplyingScrollClamp = true
        clipView.scroll(to: targetBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
        isApplyingScrollClamp = false
    }

    func scheduleDocumentRecentering() {
        guard isDocumentRecenteringScheduled == false,
              displayedDisplayMode == .singlePage
                || displayedDisplayMode?.usesBookLayout == true else { return }
        isDocumentRecenteringScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isDocumentRecenteringScheduled = false
            self.recenterDocumentViewIfNeeded()
        }
    }

    var shouldLockHorizontalPan: Bool {
        isHorizontalPanLocked && isAllPagesOverviewActive == false
    }

    func stabilizePDFScrollPosition() {
        guard let scrollView = pdfScrollView(),
              let clipView = pdfClipView() else { return }

        let backingScale = max(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1, 1)
        let alignedOrigin = NSPoint(
            x: (clipView.bounds.origin.x * backingScale).rounded() / backingScale,
            y: (clipView.bounds.origin.y * backingScale).rounded() / backingScale
        )
        let targetBounds = clipView.constrainBoundsRect(
            NSRect(origin: alignedOrigin, size: clipView.bounds.size)
        )

        guard abs(targetBounds.origin.x - clipView.bounds.origin.x) > 0.001 ||
                abs(targetBounds.origin.y - clipView.bounds.origin.y) > 0.001 else { return }
        clipView.scroll(to: targetBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    func scrollToDocumentEnd() {
        guard let scrollView = pdfScrollView(),
              let clipView = pdfClipView(),
              let documentView = pdfDocumentView(),
              let session = targetSession(),
              let document = pdfView.document,
              document.pageCount > 0,
              let page = document.page(at: document.pageCount - 1) else { return }
        let bounds = page.bounds(for: pdfView.displayBox)
        let position = ReadingPosition.pageBottom(
            pageIndex: document.pageCount - 1,
            pageBounds: bounds
        )
        let proposed = NSRect(
            x: clipView.bounds.origin.x,
            y: documentView.bounds.maxY,
            width: clipView.bounds.width,
            height: clipView.bounds.height
        )
        let target = clipView.constrainBoundsRect(proposed)
        let wasApplying = isApplyingStoreState
        isApplyingStoreState = true
        clipView.scroll(to: target.origin)
        scrollView.reflectScrolledClipView(clipView)
        isApplyingStoreState = wasApplying
        displayedReadingPosition = position
        documentStore.updateReadingPosition(position, scaleFactor: pdfView.scaleFactor, for: session.id)
    }

    func captureViewportAnchor() -> PDFViewportAnchor? {
        guard pdfView.bounds.width > 0, pdfView.bounds.height > 0 else { return nil }
        let viewportCenter = NSPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
        guard let page = pdfView.page(for: viewportCenter, nearest: true) else { return nil }
        let pagePoint = pdfView.convert(viewportCenter, to: page)
        return PDFViewportAnchor(center: .pdfView, page: page, pagePoint: pagePoint)
    }

    func restoreViewportAnchor(_ anchor: PDFViewportAnchor) {
        guard let scrollView = pdfScrollView(),
              let clipView = pdfClipView(),
              let documentView = pdfDocumentView() else { return }

        let pointInView = pdfView.convert(anchor.pagePoint, from: anchor.page)
        let pointInDoc = documentView.convert(pointInView, from: pdfView)
        // Text fit centers in the visible clip. Pinch and keyboard zoom preserve PDFView's center.
        let reference: NSView = anchor.center == .clip ? clipView : pdfView
        let centerInDoc = documentView.convert(
            NSPoint(x: reference.bounds.midX, y: reference.bounds.midY), from: reference
        )
        let desiredOrigin = NSPoint(
            x: clipView.bounds.origin.x + pointInDoc.x - centerInDoc.x,
            y: clipView.bounds.origin.y + pointInDoc.y - centerInDoc.y
        )
        let targetBounds = clipView.constrainBoundsRect(
            NSRect(origin: desiredOrigin, size: clipView.bounds.size)
        )
        guard abs(targetBounds.origin.x - clipView.bounds.origin.x) > 0.5 ||
                abs(targetBounds.origin.y - clipView.bounds.origin.y) > 0.5 else { return }
        isApplyingScrollClamp = true
        clipView.scroll(to: targetBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
        isApplyingScrollClamp = false
    }

    func restoreTopLeadingReadingPosition(page: PDFPage, point: NSPoint) {
        guard let scrollView = pdfScrollView(),
              let clipView = pdfClipView() else { return }

        let pointInPDF = pdfView.convert(point, from: page)
        let pointInClip = clipView.convert(pointInPDF, from: pdfView)
        let desiredOrigin = NSPoint(
            x: pointInClip.x - 1,
            y: clipView.isFlipped ? pointInClip.y - 1 : pointInClip.y - clipView.bounds.height + 1
        )
        let targetBounds = clipView.constrainBoundsRect(
            NSRect(origin: desiredOrigin, size: clipView.bounds.size)
        )
        guard abs(targetBounds.origin.x - clipView.bounds.origin.x) > 0.5
                || abs(targetBounds.origin.y - clipView.bounds.origin.y) > 0.5 else { return }
        isApplyingScrollClamp = true
        clipView.scroll(to: targetBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
        isApplyingScrollClamp = false
    }



}
