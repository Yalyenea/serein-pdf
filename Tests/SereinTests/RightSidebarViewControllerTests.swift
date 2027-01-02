import AppKit
import PDFKit
import Testing
@testable import Serein

@MainActor
struct RightSidebarViewControllerTests {
    @Test
    func epubHidesPDFModesAndPreservesPageModeOnReturn() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let pdf = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "epub-switch"))
        store.setRightSidebarMode(.pages, in: id)
        let sidebar = RightSidebarViewController(documentStore: store, windowID: id)
        let view = PDFView()
        view.document = try store.pdfDocument(for: pdf.id)
        sidebar.configure(pdfView: view)
        sidebar.loadViewIfNeeded()
        let buttons = findAllDescendants(of: SidebarModeButton.self, in: sidebar.view)
        let book = DocumentSession(url: URL(fileURLWithPath: "switch.epub"))
        store.sessions.append(book)
        store.windowWorkspaces[0].sessionIDs.append(book.id)
        store.activate(sessionID: book.id, in: id)

        #expect(store.isOutlineSidebarVisible(in: id))
        #expect(!sidebar.outlineViewController.view.isHidden)
        #expect(sidebar.pagesPDFView == nil)
        #expect(!sidebar.pagesGrid.testingHasDocument)
        #expect(buttons.filter { !$0.isHidden }.compactMap { RightSidebarMode(rawValue: $0.tag) } == [.outline, .search])
        store.activate(sessionID: pdf.id, in: id)
        #expect(buttons.allSatisfy { !$0.isHidden })
        #expect(store.rightSidebarMode(in: id) == .pages)
        #expect(sidebar.pagesPDFView === view)
    }

    @Test
    func thumbnailsBindOnlyWhilePagesHaveAnActiveDocument() throws {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(
            documentAt: TestPDFFixtures.makeBlankPDF(named: "pages-lazy-binding")
        )
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        let pdfView = PDFView()
        pdfView.document = try store.pdfDocument(for: session.id)
        controller.configure(pdfView: pdfView)
        controller.loadViewIfNeeded()
        let thumbnails = controller.pagesGrid
        #expect(controller.pagesPDFView == nil)
        #expect(!thumbnails.testingHasDocument)

        for mode in [RightSidebarMode.outline, .search, .annotations] {
            store.setRightSidebarMode(.pages, in: store.defaultWindowID)
            #expect(controller.pagesPDFView === pdfView)
            #expect(thumbnails.testingHasDocument)
            store.setRightSidebarMode(mode, in: store.defaultWindowID)
            #expect(controller.pagesPDFView == nil)
            #expect(!thumbnails.testingHasDocument)
        }

        let replacementPDFView = PDFView()
        replacementPDFView.document = pdfView.document
        controller.configure(pdfView: replacementPDFView)
        #expect(controller.pagesPDFView == nil)
        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        #expect(controller.pagesPDFView === replacementPDFView)

        _ = store.newBlankTab(in: store.defaultWindowID)
        #expect(controller.pagesPDFView == nil)
        #expect(!thumbnails.testingHasDocument)
    }

    @Test
    func thumbnailsSurvivePageEditsAndUndoWithoutReplacingThePDFView() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeBlankPDF(named: "pages-edit", pageCount: 3)
        let session = try store.open(documentAt: url)
        let other = store.createWindow()
        let shared = try store.open(documentAt: url, in: other)
        let controller = RightSidebarViewController(documentStore: store, windowID: store.defaultWindowID)
        let view = PDFView()
        view.document = try store.pdfDocument(for: session.id)
        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        controller.configure(pdfView: view)
        controller.loadViewIfNeeded()
        #expect(controller.pagesGrid.testingHasDocument)
        try store.editPages(.delete([0]), for: shared.id)
        #expect(view.document?.pageCount == 2)
        #expect(controller.pagesGrid.testingHasDocument)
        #expect(store.undoLastHighlight(for: session.id))
        #expect(controller.pagesGrid.testingHasDocument)
        #expect(store.redoLastHighlight(for: session.id))
        #expect(controller.pagesGrid.testingHasDocument)
        #expect(controller.pagesPDFView === view)
    }

    @Test
    func thumbnailsDetachWhenTheirSidebarIsCollapsed() throws {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(
            documentAt: TestPDFFixtures.makeBlankPDF(named: "pages-collapse")
        )
        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        let pdfView = PDFView()
        pdfView.document = try store.pdfDocument(for: session.id)
        controller.configure(pdfView: pdfView)
        controller.loadViewIfNeeded()
        let thumbnails = controller.pagesGrid
        #expect(controller.pagesPDFView === pdfView)
        let modes = try #require(findDescendant(of: SidebarModeButton.self, in: controller.view)?.superview)
        let buttons = modes.subviews.compactMap { $0 as? SidebarModeButton }
        #expect(buttons.filter { $0.state == .on }.map(\.tag) == [RightSidebarMode.pages.rawValue])

        store.setLeftSidebarVisible(false)
        #expect(controller.pagesPDFView === pdfView)
        store.setRightSidebarVisible(false)
        #expect(controller.pagesPDFView == nil)
        #expect(!thumbnails.testingHasDocument)

        store.setRightSidebarVisible(true)
        #expect(controller.pagesPDFView === pdfView)
        controller.view.frame = NSRect(x: 0, y: 0, width: 210, height: 572)
        controller.view.layoutSubtreeIfNeeded()
        #expect(thumbnails.columns == 2)
        #expect(thumbnails.cellSize.width.rounded() == thumbnails.cellSize.width)
        #expect(thumbnails.cellSize.height.rounded() == thumbnails.cellSize.height)
        controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
        controller.view.layoutSubtreeIfNeeded()
        #expect(thumbnails.columns == 3)
    }

    @Test
    func pagesFollowReaderNavigationAndReleaseDocumentDuringOverview() throws {
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "pages-follow", pageCount: 42))
        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(.init(width: 1060, height: 640))
        window.layoutIfNeeded()
        let split = try #require(window.contentViewController as? SplitViewController)
        let reader = split.readerViewController
        let grid = split.rightSidebarViewController.pagesGrid
        #expect(grid.currentPage == 0)
        grid.onPageSelected?(33)
        window.layoutIfNeeded()
        #expect(grid.currentPage == 33)
        #expect(grid.selectedPage == 33)
        #expect(grid.scrollOrigin.y > 0)
        #expect(reader.testingNavigationBackPositions.map(\.pageIndex) == [0])
        controller.navigateBack()
        window.layoutIfNeeded()
        #expect(grid.currentPage == 0)
        controller.setAllPagesOverviewActive(true)
        #expect(!grid.testingHasDocument)
        #expect(grid.testingPendingRenderIndices.isEmpty)
        controller.setAllPagesOverviewActive(false)
        #expect(grid.testingHasDocument)
    }

    @Test
    func loadingSidebarDoesNotEagerlyLoadAnnotationsPane() {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )

        controller.loadViewIfNeeded()

        #expect(controller.annotationsViewController.isViewLoaded == false)
    }

    @Test
    func selectingAnnotationsLoadsAnnotationsPane() {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        store.setRightSidebarMode(.annotations, in: store.defaultWindowID)

        #expect(controller.annotationsViewController.isViewLoaded == true)
    }

    @Test
    func reapplyingSameModeDoesNotInvalidateLayout() {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
        controller.view.layoutSubtreeIfNeeded()
        controller.view.needsLayout = false

        controller.applyStateFromStore()

        #expect(controller.view.needsLayout == false)
    }

    @Test
    func emptyWindowShowsWeakenedChrome() {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
        controller.view.layoutSubtreeIfNeeded()
        #expect(controller.testingModeBarHidden)
        #expect(controller.outlineViewController.view.isHidden)
    }

    @Test
    func blankTabAlsoShowsWeakenedChrome() {
        let store = makeIsolatedDocumentStore()
        _ = store.newBlankTab(in: store.defaultWindowID)
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        #expect(controller.testingModeBarHidden)
        #expect(controller.outlineViewController.view.isHidden)
    }

    @Test
    func openingPDFRestoresSidebarChrome() throws {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        _ = try store.open(
            documentAt: TestPDFFixtures.makeBlankPDF(named: "right-chrome-restore")
        )

        #expect(controller.testingModeBarHidden == false)
    }

    @Test
    func switchingFromPDFToBlankTabWeakensChromeAgain() throws {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        _ = try store.open(
            documentAt: TestPDFFixtures.makeBlankPDF(named: "right-chrome-blank-return")
        )

        _ = store.newBlankTab(in: store.defaultWindowID)

        #expect(controller.testingModeBarHidden)
        #expect(controller.outlineViewController.view.isHidden)
    }
}
