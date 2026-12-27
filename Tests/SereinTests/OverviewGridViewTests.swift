import AppKit
import PDFKit
import XCTest
@testable import Serein

/// Lazy thumbnail pipeline for the all-pages overview: only the viewport
/// neighborhood rasterizes, offscreen bitmaps are released, and leaving the
/// overview drops everything.
@MainActor
final class OverviewGridViewTests: XCTestCase {
    private let viewportSize = CGSize(width: 800, height: 600)

    func testOverviewRendersOnlyViewportNeighborhoodInsteadOfWholeDocument() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)

        grid.testingFlushRenders()

        // 3 columns × stride 180: viewport rows 0...3, one-screen prefetch
        // extends to row 6 → indices 0...20 out of 60 pages.
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0...20))
        XCTAssertEqual(grid.testingLiveItemViewCount, 21)
        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)
    }

    func testOverviewRendersAllPagesWhenWholeGridFits() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 6)

        grid.testingFlushRenders()

        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0..<6))
    }

    func testClipViewScrollingRendersNewNeighborhoodReleasesFarPagesAndRestoresVisiblePages() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0...20))

        // Viewport y ∈ [1810, 2410): visible rows 10...13, buffered rows 6...16.
        XCTAssertTrue(grid.testingClipViewScroll(to: CGPoint(x: 0, y: 1810)))
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(18...50))
        XCTAssertEqual(grid.testingLiveItemViewCount, 33)

        // NSCache may evict offscreen bitmaps under memory pressure. Reuse any
        // survivors immediately and render cache misses before checking recovery.
        XCTAssertTrue(grid.testingClipViewScroll(to: .zero))
        let topPages = Set(0...20)
        XCTAssertTrue(grid.testingThumbnailImageIndices.isSubset(of: topPages))
        XCTAssertEqual(grid.testingPendingRenderIndices, topPages.subtracting(grid.testingThumbnailImageIndices))
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, topPages)
        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)
    }

    func testScrollingEntireGridKeepsLiveThumbnailsBounded() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)
        grid.testingFlushRenders()

        // Walk the viewport through every row of the grid. At no point may
        // more than the viewport neighborhood hold a bitmap, no matter how
        // many pages have been visited.
        let stride: CGFloat = 180
        var maxLive = 0
        var y: CGFloat = 0
        let maxY = CGFloat(20) * stride + 20
        while y <= maxY {
            grid.testingScroll(to: CGRect(origin: CGPoint(x: 0, y: y), size: viewportSize))
            grid.testingFlushRenders()
            maxLive = max(maxLive, grid.testingThumbnailImageIndices.count)
            y += viewportSize.height
        }

        // 800x600 viewport, 3 columns: visible 4 rows plus a one-screen buffer
        // on each side ≈ 11 rows × 3 = 33 cells — far below the 60-page total.
        XCTAssertLessThanOrEqual(maxLive, 36)
        XCTAssertFalse(grid.testingThumbnailImageIndices.isEmpty)
    }

    func testRapidClipViewScrollingCancelsStaleRenderNeighborhoods() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 600)

        // Move several screens without waiting for the prior neighborhood to
        // rasterize, matching a fast scrollbar drag through a long document.
        XCTAssertTrue(grid.testingClipViewScroll(to: CGPoint(x: 0, y: 6_000)))
        XCTAssertTrue(grid.testingClipViewScroll(to: CGPoint(x: 0, y: 12_000)))
        XCTAssertTrue(grid.testingClipViewScroll(to: CGPoint(x: 0, y: 24_000)))

        let finalViewport = CGRect(x: 0, y: 24_000, width: 800, height: 600)
        let expected = Set(
            OverviewGridLayout.visibleCellIndices(
                pageCount: 600,
                columns: 3,
                cellSize: CGSize(width: 120, height: 170),
                spacing: 10,
                origin: CGPoint(x: 210, y: 10),
                viewport: finalViewport.insetBy(dx: -800, dy: -600)
            )
        )

        XCTAssertTrue(grid.testingPendingRenderIndices.isSubset(of: expected))
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, expected)
    }

    func testZoomingReRendersOnlyVisibleCellsAtNewSize() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0...20))

        grid.applyLayout(columns: 2, cellSize: CGSize(width: 240, height: 340))
        grid.testingFlushRenders()

        // 2 columns × stride 350: buffered rows 0...3 → indices 0...7.
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0...7))
        for index in 0...7 {
            XCTAssertEqual(
                grid.testingThumbnailPointSize(at: index),
                CGSize(width: 240, height: 322)
            )
        }
    }

    func testHiddenGridLifecycleNeverRendersUntilShownAndReleasesOnHide() {
        _ = NSApplication.shared
        let grid = OverviewGridView(frame: NSRect(origin: .zero, size: viewportSize))
        grid.isHidden = true

        // configure/applyLayout run while hidden (the real entry sequence
        // configures before unhiding) — nothing may rasterize.
        grid.configure(document: TestPDFFixtures.makeBlankDocument(pageCount: 60))
        grid.applyLayout(columns: 3, cellSize: CGSize(width: 120, height: 170))
        grid.layoutSubtreeIfNeeded()
        grid.testingFlushRenders()
        XCTAssertTrue(grid.testingThumbnailImageIndices.isEmpty)

        // Showing renders; hiding releases everything; showing re-renders.
        grid.isHidden = false
        grid.testingFlushRenders()
        XCTAssertFalse(grid.testingThumbnailImageIndices.isEmpty)

        grid.isHidden = true
        XCTAssertTrue(grid.testingThumbnailImageIndices.isEmpty)
        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)

        grid.isHidden = false
        grid.testingFlushRenders()
        XCTAssertFalse(grid.testingThumbnailImageIndices.isEmpty)
    }

    func testConfiguringAnotherDocumentRebuildsItems() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)
        grid.testingFlushRenders()

        grid.configure(document: TestPDFFixtures.makeBlankDocument(pageCount: 4))
        grid.applyLayout(columns: 2, cellSize: CGSize(width: 240, height: 340))
        grid.testingFlushRenders()

        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0..<4))
    }

    func testReleaseDocumentDropsCellsAndPreventsFurtherRendering() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 60)
        grid.testingFlushRenders()
        XCTAssertTrue(grid.testingHasDocument)
        XCTAssertFalse(grid.testingThumbnailImageIndices.isEmpty)

        grid.releaseDocument()

        XCTAssertFalse(grid.testingHasDocument)
        XCTAssertEqual(grid.testingLiveItemViewCount, 0)
        XCTAssertEqual(grid.testingReusableItemViewCount, 0)
        XCTAssertTrue(grid.testingThumbnailImageIndices.isEmpty)
        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)
        grid.testingScroll(to: CGRect(origin: CGPoint(x: 0, y: 1_800), size: viewportSize))
        grid.testingFlushRenders()
        XCTAssertTrue(grid.testingThumbnailImageIndices.isEmpty)
    }

    func testCancellingQueuedRendersReleasesDocumentBeforeQueueResumes() {
        _ = NSApplication.shared
        let grid = OverviewGridView(frame: NSRect(origin: .zero, size: viewportSize))
        grid.testingRendersSuspended = true
        defer { grid.testingRendersSuspended = false }
        weak var previousDocument: PDFDocument?
        autoreleasepool {
            let document = TestPDFFixtures.makeBlankDocument(pageCount: 60)
            previousDocument = document
            grid.configure(document: document)
            grid.applyLayout(columns: 3, cellSize: CGSize(width: 120, height: 170))
            grid.layoutSubtreeIfNeeded()
        }
        XCTAssertNotNil(previousDocument)
        XCTAssertFalse(grid.testingPendingRenderIndices.isEmpty)

        grid.releaseDocument()

        XCTAssertNil(previousDocument)
        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)

        // A new generation remains renderable after the old queue was cancelled.
        grid.configure(document: TestPDFFixtures.makeBlankDocument(pageCount: 4))
        grid.testingRendersSuspended = false
        grid.testingFlushRenders()
        XCTAssertEqual(grid.testingThumbnailImageIndices, Set(0..<4))
    }

    func testMissingPageDoesNotLeaveThumbnailRenderPending() {
        _ = NSApplication.shared
        let grid = OverviewGridView(frame: NSRect(origin: .zero, size: viewportSize))
        grid.configure(document: MissingPageDocument())
        grid.applyLayout(columns: 1, cellSize: CGSize(width: 120, height: 170))
        grid.layoutSubtreeIfNeeded()

        grid.testingFlushRenders()

        XCTAssertTrue(grid.testingPendingRenderIndices.isEmpty)
        XCTAssertTrue(grid.testingThumbnailImageIndices.isEmpty)
    }

    func testLeavingPDFWhileOverviewIsOpenReleasesPreviousGrid() throws {
        _ = NSApplication.shared
        for opensBlankTab in [false, true] {
            let store = makeIsolatedDocumentStore()
            let session = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "overview-lifecycle"))
            let reader = ReaderViewController(documentStore: store)
            reader.targetSessionID = session.id
            reader.loadViewIfNeeded()
            reader.setAllPagesOverviewActive(true)
            XCTAssertTrue(reader.testingOverviewRetainsDocument)

            if opensBlankTab {
                reader.targetSessionID = store.newBlankTab().id
            } else {
                store.close(sessionID: session.id)
            }

            XCTAssertFalse(reader.isAllPagesOverviewActive)
            XCTAssertFalse(reader.testingOverviewRetainsDocument)
            XCTAssertNil(reader.pdfView.document)
        }
    }

    func testEmptyReaderDoesNotEnterOverview() {
        _ = NSApplication.shared
        let reader = ReaderViewController(documentStore: makeIsolatedDocumentStore())
        reader.loadViewIfNeeded()

        reader.setAllPagesOverviewActive(true)

        XCTAssertFalse(reader.isAllPagesOverviewActive)
        XCTAssertFalse(reader.testingOverviewRetainsDocument)
    }

    func testOverviewNavigationKeepsReadingOriginAndZoomAnchor() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "grid-jump", pageCount: 96))
        store.setRightSidebarVisible(true)
        let main = MainWindowController(documentStore: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        window.setContentSize(NSSize(width: 800, height: 520))
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let reader = split.readerViewController
        let grid = reader.overviewGridView
        window.layoutIfNeeded()
        XCTAssertTrue(reader.go(to: ReadingPosition(pageIndex: 69, point: CGPoint(x: 0, y: 219)), recordHistory: false))
        let origin = try XCTUnwrap(reader.currentReadingPosition())
        let scale = reader.pdfView.scaleFactor
        let previousWidth = reader.view.bounds.width
        main.setAllPagesOverviewActive(true)
        window.layoutIfNeeded()
        XCTAssertTrue(store.isRightSidebarVisible)
        XCTAssertGreaterThan(reader.view.bounds.width, previousWidth)
        XCTAssertEqual(grid.currentPage, 69)
        XCTAssertEqual(grid.selectedPage, 69)
        XCTAssertTrue(grid.convert(grid.bounds, to: nil).contains(grid.pageFrameInWindow(at: 69)))
        window.sendEvent(makeKeyEvent(characters: "h", window: window))
        XCTAssertEqual(grid.selectedPage, 68)
        window.sendEvent(makeKeyEvent(characters: "3", window: window))
        window.sendEvent(makeKeyEvent(characters: "7", window: window))
        XCTAssertEqual(grid.selectedPage, 36)
        XCTAssertEqual(grid.currentPage, 69)
        let y = grid.pageFrameInWindow(at: 36).midY
        reader.zoomIn()
        XCTAssertEqual(grid.pageFrameInWindow(at: 36).midY, y, accuracy: 1)
        let width = grid.pageWidth
        XCTAssertTrue(reader.testingNavigationBackPositions.isEmpty)
        window.sendEvent(makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: window))
        XCTAssertFalse(reader.isAllPagesOverviewActive)
        XCTAssertTrue(reader.testingNavigationBackPositions.isEmpty)
        XCTAssertEqual(reader.view.bounds.width, previousWidth, accuracy: 1)
        XCTAssertEqual(reader.pdfView.scaleFactor, scale, accuracy: 0.01)
        let restored = try XCTUnwrap(reader.currentReadingPosition())
        XCTAssertEqual(restored.pageIndex, origin.pageIndex)
        XCTAssertEqual(restored.pointY, origin.pointY, accuracy: 1)
        main.setAllPagesOverviewActive(true)
        XCTAssertEqual(grid.pageWidth, width, accuracy: 0.1)
        XCTAssertEqual(grid.selectedPage, 69)
        window.sendEvent(makeKeyEvent(characters: "l", window: window))
        window.sendEvent(makeReturnKeyEvent(in: window))
        XCTAssertEqual(store.session(for: session.id)?.currentPageIndex, 70)
        XCTAssertFalse(reader.isAllPagesOverviewActive)
        XCTAssertEqual(reader.testingNavigationBackPositions.map(\.pageIndex), [69])
    }

    func testOverviewPreviewAndKeyboardSelectionHaveSeparateLifetimes() {
        _ = NSApplication.shared
        let grid = makeLaidOutGrid(pageCount: 8)
        XCTAssertTrue(grid.handleKeyEvent(makeKeyEvent(characters: "j")))
        XCTAssertEqual(grid.selectedPage, 3)
        XCTAssertTrue(grid.handleKeyEvent(makeKeyEvent(characters: " ", keyCode: 49)))
        XCTAssertTrue(grid.isPreviewVisible)
        XCTAssertTrue(grid.handleKeyEvent(makeKeyEvent(characters: "", keyCode: 125)))
        XCTAssertEqual(grid.selectedPage, 6)
        XCTAssertTrue(grid.isPreviewVisible)
        let keyUp = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0.5,
                                     windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                     isARepeat: false, keyCode: 49)!
        XCTAssertTrue(grid.handleKeyEvent(keyUp))
        XCTAssertFalse(grid.isPreviewVisible)
        XCTAssertEqual(grid.selectedPage, 6)
        XCTAssertFalse(grid.handleKeyEvent(makeKeyEvent(characters: "k", modifierFlags: .command)))
        XCTAssertTrue(grid.handleKeyEvent(makeKeyEvent(characters: " ", keyCode: 49)))
        grid.releaseDocument()
        XCTAssertFalse(grid.isPreviewVisible)
        XCTAssertFalse(grid.testingHasDocument)
    }

    func testOverviewWidthRestoresByFileAndWorkspaceWithoutChangingReadingScale() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let files = TestInMemoryReadingStateStore()
        let store = makeIsolatedDocumentStore(persistence: persistence, readingStateStore: files)
        let first = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "overview-zoom"))
        let other = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "overview-zoom-other"))
        store.setOverviewPageWidth(166, for: first.id)
        let workspace = makeIsolatedDocumentStore(persistence: persistence)
        try workspace.restorePersistedState()
        XCTAssertEqual(workspace.session(for: first.id)?.overviewPageWidth, 166)
        XCTAssertNil(workspace.session(for: other.id)?.overviewPageWidth)
        let reopened = try makeIsolatedDocumentStore(readingStateStore: files).open(documentAt: first.url)
        XCTAssertEqual(reopened.overviewPageWidth, 166)
        XCTAssertEqual(reopened.zoomScale, first.zoomScale)
        XCTAssertEqual(reopened.lastReadPosition, first.lastReadPosition)
    }

    private func makeLaidOutGrid(pageCount: Int) -> OverviewGridView {
        let grid = OverviewGridView(frame: NSRect(origin: .zero, size: viewportSize))
        grid.configure(document: TestPDFFixtures.makeBlankDocument(pageCount: pageCount))
        grid.applyLayout(columns: 3, cellSize: CGSize(width: 120, height: 170), spacing: 10, edgeInset: 10)
        grid.layoutSubtreeIfNeeded()
        return grid
    }
}

private final class MissingPageDocument: PDFDocument {
    override var pageCount: Int { 1 }
    override func page(at index: Int) -> PDFPage? { nil }
}
