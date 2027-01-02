import AppKit
import PDFKit

struct NavigationHistoryEntry: Equatable {
    let sessionID: UUID
    let location: ReadingLocation

    init(sessionID: UUID, position: ReadingPosition) {
        self.sessionID = sessionID
        self.location = .pdf(position)
    }

    init(sessionID: UUID, location: ReadingLocation) {
        self.sessionID = sessionID
        self.location = location
    }
}

struct PendingExternalNavigation {
    let token: Int
    let origin: NavigationHistoryEntry
}

extension ReaderViewController {
    @discardableResult
    func goToNextPage() -> Bool {
        epubReader?.advance(by: 0.92) ?? turnPage(by: 1)
    }

    @discardableResult
    func goToPreviousPage() -> Bool {
        epubReader?.advance(by: -0.92) ?? turnPage(by: -1)
    }

    @discardableResult
    func goToPreviousPageBottom() -> Bool {
        guard isAllPagesOverviewActive == false,
              let session = targetSession(),
              session.id == displayedSessionID,
              let document = pdfView.document,
              let currentPageIndex = currentPageIndexForNavigation(in: document) else { return false }

        let currentStop = session.displayMode.usesTwoUpLayout
            ? normalizedSpreadLead(
                currentPageIndex,
                pageCount: document.pageCount,
                displayMode: session.displayMode
            )
            : currentPageIndex
        let targetPageIndex = session.displayMode.usesTwoUpLayout
            ? adjacentSpreadLead(from: currentStop, direction: -1, displayMode: session.displayMode)
            : max(currentStop - 1, 0)
        guard targetPageIndex != currentStop else { return false }
        let pageIndex = session.displayMode.usesBookLayout
            ? trailingPageIndex(forSpreadLead: targetPageIndex, pageCount: document.pageCount)
            : targetPageIndex
        guard let page = document.page(at: pageIndex) else { return false }
        let pageBounds = page.bounds(for: pdfView.displayBox)
        return go(
            to: ReadingPosition(
                pageIndex: pageIndex,
                point: NSPoint(
                    x: session.displayMode.usesBookLayout ? pageBounds.maxX : pageBounds.minX,
                    y: pageBounds.minY
                )
            ),
            recordHistory: false
        )
    }

    @discardableResult
    func scrollHalfPageDown() -> Bool {
        epubReader?.advance(by: 0.5) ?? scrollByViewportFraction(0.5)
    }

    @discardableResult
    func scrollHalfPageUp() -> Bool {
        epubReader?.advance(by: -0.5) ?? scrollByViewportFraction(-0.5)
    }

    func goToFirstPage() {
        _ = goToPage(0)
    }

    func goToLastPage() {
        if let epubReader { epubReader.goToEnd(); return }
        guard let document = pdfView.document,
              document.pageCount > 0,
              let page = document.page(at: document.pageCount - 1) else { return }
        let bounds = page.bounds(for: pdfView.displayBox)
        _ = go(
            to: ReadingPosition(
                pageIndex: document.pageCount - 1,
                point: NSPoint(x: bounds.minX, y: bounds.minY)
            )
        )
        scrollToDocumentEnd()
    }

    func navigateBack() {
        while let target = navigationBackStack.last {
            guard isHistoryEntryAvailable(target) else {
                navigationBackStack.removeLast()
                continue
            }
            let current = currentHistoryEntry()
            guard playOwnedHistory(to: target) else { return }
            navigationBackStack.removeLast()
            if let current, navigationForwardStack.last != current {
                navigationForwardStack.append(current)
            }
            return
        }
    }

    func navigateForward() {
        while let target = navigationForwardStack.last {
            guard isHistoryEntryAvailable(target) else {
                navigationForwardStack.removeLast()
                continue
            }
            let current = currentHistoryEntry()
            guard playOwnedHistory(to: target) else { return }
            navigationForwardStack.removeLast()
            if let current {
                pushBackHistory(current)
            }
            return
        }
    }

    var canGoBack: Bool {
        navigationBackStack.contains(where: isHistoryEntryAvailable)
    }
    var canGoForward: Bool {
        navigationForwardStack.contains(where: isHistoryEntryAvailable)
    }

    /// Test seam: owned history page indices (back stack, oldest → newest).
    var testingNavigationBackPageIndices: [Int] { testingNavigationBackPositions.map(\.pageIndex) }
    var testingReferencePreviewContent: ReferencePreviewViewController? { referencePreview.content }
    /// Test seam: owned history positions (back stack, oldest → newest).
    var testingNavigationBackPositions: [ReadingPosition] { navigationBackStack.compactMap(\.location.pdfPosition) }
    /// Test seam: owned history session IDs (back stack, oldest → newest).
    var testingNavigationBackSessionIDs: [UUID] { navigationBackStack.map(\.sessionID) }
    /// Test seam: owned history page indices (forward stack, nearest → furthest).
    var testingNavigationForwardPageIndices: [Int] { navigationForwardStack.compactMap(\.location.pdfPosition?.pageIndex) }
    /// Test seam: live PDFKit viewport anchor.
    var testingCurrentReadingPosition: ReadingPosition? { currentReadingPosition() }
    var testingHasPendingReadingPositionWriteback: Bool {
        pendingReadingPositionWriteback != nil
    }

    func testingScheduleReadingPositionWriteback(
        _ position: ReadingPosition,
        for sessionID: UUID
    ) {
        scheduleReadingPositionWriteback(
            position,
            scaleFactor: pdfView.scaleFactor,
            for: sessionID
        )
    }

    func testingFlushReadingPositionWriteback() {
        flushPendingReadingPosition()
    }

    var testingFindBarStatusText: String {
        findBarView.testingStatusText
    }

    @discardableResult
    func goToPage(_ pageIndex: Int) -> Bool {
        if let epubReader {
            guard pageIndex >= 0, pageIndex < epubReader.chapterCount else { return false }
            epubReader.go(to: EPUBPosition(chapter: pageIndex, offset: 0), recordHistory: true)
            return true
        }
        return jumpToPage(pageIndex, recordHistory: true)
    }

    /// Exact navigation entry point for Outline and other page-point targets.
    @discardableResult
    func go(to position: ReadingPosition, recordHistory: Bool = true) -> Bool {
        guard let document = pdfView.document,
              position.pageIndex >= 0,
              position.pageIndex < document.pageCount,
              let page = document.page(at: position.pageIndex) else { return false }

        // A split resize can move the live clip while the saved history anchor stays unchanged.
        let current = recordHistory ? historyAnchorPosition() : currentReadingPosition()
        if current == position { return true }
        if recordHistory {
            recordNavigationHistoryBeforeJump()
        }
        applyProgrammaticDestination(page: page, point: position.point, storePosition: position)
        return true
    }

    func navigate(toInternalLink destination: PDFDestination) -> Bool {
        guard let document = pdfView.document,
              let page = destination.page else { return false }
        let pageIndex = document.index(for: page)
        guard pageIndex >= 0, pageIndex < document.pageCount else { return false }
        return go(
            to: ReadingPosition(pageIndex: pageIndex, point: ReferenceLinkDestination.navigationPoint(for: destination)),
            recordHistory: true
        )
    }

    @discardableResult
    func openInSplit(destination: PDFDestination, layout: ReaderSplitLayout) -> Bool {
        guard let sourceSessionID = displayedSessionID,
              let document = pdfView.document,
              let page = destination.page else { return false }
        let pageIndex = document.index(for: page)
        guard (0..<document.pageCount).contains(pageIndex) else { return false }
        flushPendingReadingPositionWriteback()
        return onSplitRequested?(
            sourceSessionID,
            ReadingPosition(pageIndex: pageIndex, point: ReferenceLinkDestination.navigationPoint(for: destination)),
            layout
        ) ?? false
    }

    @discardableResult
    func jumpToPage(_ pageIndex: Int, recordHistory: Bool) -> Bool {
        guard let document = pdfView.document,
              pageIndex >= 0,
              pageIndex < document.pageCount,
              let page = document.page(at: pageIndex) else { return false }

        let bounds = page.bounds(for: pdfView.displayBox)
        let target = ReadingPosition(
            pageIndex: pageIndex,
            point: NSPoint(x: bounds.minX, y: bounds.maxY)
        )
        return go(to: target, recordHistory: recordHistory)
    }

    func historyAnchorPosition() -> ReadingPosition? {
        // Clip-bounds tracking keeps this exact for user scrolling, while
        // programmatic navigation pins the intentional point before PDFKit settles.
        if let displayed = displayedReadingPosition {
            return displayed
        }
        if let live = currentReadingPosition() {
            return live
        }
        guard let page = pdfView.currentPage,
              let document = pdfView.document else { return nil }
        let bounds = page.bounds(for: pdfView.displayBox)
        return ReadingPosition(
            pageIndex: document.index(for: page),
            point: NSPoint(x: bounds.minX, y: bounds.maxY)
        )
    }

    func recordNavigationHistoryBeforeJump() {
        // Always record intentional jumps (even while a prior history epoch is
        // still open for deferred PDFKit page-change events).
        guard let current = currentHistoryEntry() else { return }
        recordNavigationOrigin(current)
    }

    func recordNavigationOrigin(_ origin: NavigationHistoryEntry) {
        pushBackHistory(origin)
        navigationForwardStack.removeAll(keepingCapacity: true)
    }

    /// Records the current session + exact viewport before a known cross-session
    /// destination replaces this pane.
    func recordCurrentPositionForNavigation() {
        recordNavigationHistoryBeforeJump()
    }

    /// Begins a native Pages / PDF link navigation. The origin is committed only
    /// after PDFKit reports a genuinely different page-point target.
    func beginExternalNavigation() {
        guard isNavigatingHistory == false,
              let origin = currentHistoryEntry() else { return }
        externalNavigationToken += 1
        pendingExternalNavigation = PendingExternalNavigation(
            token: externalNavigationToken,
            origin: origin
        )
    }

    /// Completes the native navigation after `super.mouseDown`; defer one turn so
    /// PDFKit can settle same-page destinations before comparing exact points.
    func commitExternalNavigation() {
        guard let pendingExternalNavigation else { return }
        let token = pendingExternalNavigation.token
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.completeExternalNavigation(token: token, target: self.liveHistoryEntry())
        }
    }

    func completeExternalNavigation(
        token: Int? = nil,
        target: NavigationHistoryEntry?
    ) {
        guard let pending = pendingExternalNavigation,
              token == nil || pending.token == token else { return }
        pendingExternalNavigation = nil
        guard let target, target != pending.origin else { return }
        recordNavigationOrigin(pending.origin)
    }

    func currentHistoryEntry() -> NavigationHistoryEntry? {
        if let epubReader {
            epubReader.flushPosition()
            return NavigationHistoryEntry(sessionID: historySessionID(for: epubReader.sessionID), location: .epub(epubReader.historyPosition))
        }
        guard let sessionID = displayedSessionID,
              let position = historyAnchorPosition() else { return nil }
        return NavigationHistoryEntry(
            sessionID: historySessionID(for: sessionID),
            position: position
        )
    }

    func liveHistoryEntry() -> NavigationHistoryEntry? {
        guard let sessionID = displayedSessionID,
              let position = currentReadingPosition() else { return nil }
        return NavigationHistoryEntry(
            sessionID: historySessionID(for: sessionID),
            position: position
        )
    }

    func historySessionID(for displayedSessionID: UUID) -> UUID {
        documentStore.publicSessionID(forDisplayedSessionID: displayedSessionID, in: windowID) ?? displayedSessionID
    }

    func pushBackHistory(_ entry: NavigationHistoryEntry) {
        // Same-page points are distinct history stops; only an exact entry is duplicate.
        guard navigationBackStack.last != entry else { return }
        navigationBackStack.append(entry)
        if navigationBackStack.count > 100 {
            navigationBackStack.removeFirst()
        }
    }

    func isHistoryEntryAvailable(_ entry: NavigationHistoryEntry) -> Bool {
        guard documentStore.session(for: entry.sessionID) != nil,
              let workspace = documentStore.windowWorkspace(for: windowID) else { return false }
        return workspace.sessionIDs.contains(entry.sessionID)
            || workspace.primarySessionID == entry.sessionID
            || workspace.secondarySessionID == entry.sessionID
    }

    @discardableResult
    func playOwnedHistory(to entry: NavigationHistoryEntry) -> Bool {
        guard isHistoryEntryAvailable(entry) else { return false }
        let epoch = beginHistoryNavigation()
        defer { endHistoryNavigation(epoch) }

        var playbackSessionID = entry.sessionID
        if displayedSessionID.map(historySessionID(for:)) != entry.sessionID {
            guard let resolvedSessionID = onHistorySessionNavigationRequested?(entry.sessionID),
                  displayedSessionID == resolvedSessionID else { return false }
            playbackSessionID = resolvedSessionID
        }
        if case .epub(let position) = entry.location {
            guard let epubReader else { return false }
            epubReader.go(to: position, recordHistory: false)
            return true
        }
        guard let position = entry.location.pdfPosition, documentStore.session(for: playbackSessionID) != nil,
              let document = pdfView.document,
              position.pageIndex >= 0,
              position.pageIndex < document.pageCount,
              let page = document.page(at: position.pageIndex) else { return false }
        applyProgrammaticDestination(
            page: page,
            point: position.point,
            storePosition: position
        )
        return true
    }

    func beginHistoryNavigation() -> Int {
        historyNavigationEpoch += 1
        return historyNavigationEpoch
    }

    /// Hold the epoch through deferred PDFKit page-change notifications so they
    /// cannot clear the forward stack right after Cmd+[.
    func endHistoryNavigation(_ epoch: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.historyNavigationEpoch == epoch else { return }
            self.historyNavigationEpoch = 0
        }
    }

    func applyProgrammaticDestination(
        page: PDFPage,
        point: NSPoint,
        storePosition: ReadingPosition
    ) {
        chromeResizeState = nil
        if isApplyingStoreState {
            // Discard stale queued scroll samples so applying a newer store
            // state (e.g., scale or position) cannot be overwritten by an older sample.
            readingPositionWritebackWorkItem?.cancel()
            readingPositionWritebackWorkItem = nil
            pendingReadingPositionWriteback = nil
        } else {
            flushPendingReadingPositionWriteback()
        }
        let destination = PDFDestination(page: page, at: point)
        // Suppress PDFViewPageChanged during jump: at go(to:) time the clipView
        // hasn't updated yet, so currentReadingPosition() would capture stale
        // coordinates and write them back to the store, causing a rollback.
        let wasApplying = isApplyingStoreState
        isApplyingStoreState = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            pdfView.go(to: destination)
        }
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        syncPDFMarginBackgroundAfterPDFKitLayout()
        recenterDocumentViewIfNeeded()
        restoreTopLeadingReadingPosition(page: page, point: point)
        pdfView.layoutDocumentView()
        pdfView.layoutSubtreeIfNeeded()
        recenterDocumentViewIfNeeded()
        restoreTopLeadingReadingPosition(page: page, point: point)
        stabilizePDFScrollPosition()
        isApplyingStoreState = wasApplying

        displayedReadingPosition = storePosition
        syncPageCounter()
        publishViewportPosition()
        if wasApplying == false,
           let session = targetSession(),
           session.id == displayedSessionID {
            _ = schedulePendingFit(for: session)
            documentStore.updateReadingPosition(
                storePosition,
                scaleFactor: pdfView.scaleFactor,
                for: session.id
            )
        }
    }

    @discardableResult
    func schedulePendingFit(for session: DocumentSession) -> Bool {
        switch session.scaleMode {
        case .fitWidth, .fitTextWidth:
            pendingFitWidthSessionID = session.id
            lastAppliedFitBoundsWidth = -1
            view.needsLayout = true
            return true
        case .fitHeight:
            pendingFitHeightSessionID = session.id
            lastAppliedFitBoundsHeight = -1
            view.needsLayout = true
            return true
        case .manual:
            return false
        }
    }

    @discardableResult
    func turnPage(by direction: Int) -> Bool {
        guard direction != 0,
              isAllPagesOverviewActive == false,
              let session = targetSession(),
              session.id == displayedSessionID,
              let document = pdfView.document,
              let currentPageIndex = currentPageIndexForNavigation(in: document) else { return false }

        let currentStop: Int
        let targetPageIndex: Int
        if session.displayMode.usesTwoUpLayout {
            currentStop = normalizedSpreadLead(
                currentPageIndex,
                pageCount: document.pageCount,
                displayMode: session.displayMode
            )
            let lastSpreadLead = normalizedSpreadLead(
                document.pageCount - 1,
                pageCount: document.pageCount,
                displayMode: session.displayMode
            )
            let adjacentLead = adjacentSpreadLead(
                from: currentStop,
                direction: direction,
                displayMode: session.displayMode
            )
            targetPageIndex = min(max(adjacentLead, 0), lastSpreadLead)
        } else {
            currentStop = currentPageIndex
            targetPageIndex = min(max(currentPageIndex + direction, 0), document.pageCount - 1)
        }
        guard targetPageIndex != currentStop else { return false }

        // Sequential page-turn is not a history stop (same as continuous scroll).
        if session.displayMode.usesBookLayout, direction < 0 {
            let pageIndex = trailingPageIndex(
                forSpreadLead: targetPageIndex,
                pageCount: document.pageCount
            )
            guard let page = document.page(at: pageIndex) else { return false }
            let bounds = page.bounds(for: pdfView.displayBox)
            return go(
                to: ReadingPosition(
                    pageIndex: pageIndex,
                    point: NSPoint(x: bounds.maxX, y: bounds.maxY)
                ),
                recordHistory: false
            )
        }
        return jumpToPage(targetPageIndex, recordHistory: false)
    }

    func normalizedSpreadLead(
        _ pageIndex: Int,
        pageCount: Int,
        displayMode: ReaderDisplayMode
    ) -> Int {
        guard pageCount > 0 else { return 0 }
        let clamped = min(max(pageIndex, 0), pageCount - 1)
        if displayMode.usesBookLayout {
            guard clamped > 0 else { return 0 }
            return clamped.isMultiple(of: 2) ? clamped - 1 : clamped
        }
        return clamped.isMultiple(of: 2) ? clamped : clamped - 1
    }

    func adjacentSpreadLead(
        from currentLead: Int,
        direction: Int,
        displayMode: ReaderDisplayMode
    ) -> Int {
        guard displayMode.usesBookLayout else { return currentLead + direction * 2 }
        if direction > 0 {
            return currentLead == 0 ? 1 : currentLead + 2
        }
        return currentLead <= 1 ? 0 : currentLead - 2
    }

    func trailingPageIndex(forSpreadLead lead: Int, pageCount: Int) -> Int {
        guard lead > 0, lead + 1 < pageCount else { return lead }
        return lead + 1
    }

    func currentPageIndexForNavigation(in document: PDFDocument) -> Int? {
        // Prefer the intentional displayed page over viewport sampling (can lag
        // right after a jump, especially in headless tests).
        if let displayed = displayedReadingPosition,
           displayed.pageIndex >= 0,
           displayed.pageIndex < document.pageCount {
            return displayed.pageIndex
        }
        if let position = currentReadingPosition(),
           position.pageIndex >= 0,
           position.pageIndex < document.pageCount {
            return position.pageIndex
        }

        guard let currentPage = pdfView.currentPage else { return nil }
        return document.index(for: currentPage)
    }

    var currentPageCount: Int { epubReader?.chapterCount ?? pdfView.document?.pageCount ?? 0 }

    var usesContinuousScrolling: Bool {
        if epubReader != nil { return true }
        guard let mode = targetSession()?.displayMode else { return false }
        return mode == .singlePageContinuous || mode == .twoUpContinuous
    }

    var usesBookLayout: Bool {
        targetSession()?.displayMode.usesBookLayout == true
    }

    var isAllPagesOverviewActive: Bool {
        !overviewGridView.isHidden
    }
}
