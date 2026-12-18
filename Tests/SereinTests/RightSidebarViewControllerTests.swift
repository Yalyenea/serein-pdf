import AppKit
import PDFKit
import Testing
@testable import Serein

@MainActor
struct RightSidebarViewControllerTests {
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
        let thumbnails = try #require(
            findDescendant(of: NavigationTrackingPDFThumbnailView.self, in: controller.view)
        )
        #expect(thumbnails.pdfView == nil)

        for mode in [RightSidebarMode.outline, .search, .annotations] {
            store.setRightSidebarMode(.pages, in: store.defaultWindowID)
            #expect(thumbnails.pdfView === pdfView)
            store.setRightSidebarMode(mode, in: store.defaultWindowID)
            #expect(thumbnails.pdfView == nil)
        }

        let replacementPDFView = PDFView()
        replacementPDFView.document = pdfView.document
        controller.configure(pdfView: replacementPDFView)
        #expect(thumbnails.pdfView == nil)
        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        #expect(thumbnails.pdfView === replacementPDFView)

        _ = store.newBlankTab(in: store.defaultWindowID)
        #expect(thumbnails.pdfView == nil)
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
        let thumbnails = try #require(
            findDescendant(of: NavigationTrackingPDFThumbnailView.self, in: controller.view)
        )
        #expect(thumbnails.pdfView === pdfView)
        let modes = try #require(findDescendant(of: SidebarModeButton.self, in: controller.view)?.superview)
        let buttons = modes.subviews.compactMap { $0 as? SidebarModeButton }
        #expect(buttons.filter { $0.state == .on }.map(\.tag) == [RightSidebarMode.pages.rawValue])

        store.setLeftSidebarVisible(false)
        #expect(thumbnails.pdfView === pdfView)
        store.setRightSidebarVisible(false)
        #expect(thumbnails.pdfView == nil)

        store.setRightSidebarVisible(true)
        #expect(thumbnails.pdfView === pdfView)
        controller.view.frame = NSRect(x: 0, y: 0, width: 210, height: 572)
        controller.view.layoutSubtreeIfNeeded()
        #expect(thumbnails.maximumNumberOfColumns == 2)
        #expect(thumbnails.thumbnailSize.width.rounded() == thumbnails.thumbnailSize.width)
        #expect(thumbnails.thumbnailSize.height.rounded() == thumbnails.thumbnailSize.height)
        controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
        controller.view.layoutSubtreeIfNeeded()
        #expect(thumbnails.maximumNumberOfColumns == 3)
    }

    @Test
    func pageThumbnailIntentForwardsThroughSidebar() throws {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        var phases: [String] = []
        controller.onWillNavigateFromPages = { phases.append("will") }
        controller.onDidNavigateFromPages = { phases.append("did") }
        controller.loadViewIfNeeded()
        let thumbnailView = try #require(
            findDescendant(of: NavigationTrackingPDFThumbnailView.self, in: controller.view)
        )

        thumbnailView.notifyWillNavigate()
        thumbnailView.notifyDidNavigate()

        #expect(phases == ["will", "did"])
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
        // M12-011: no document → mode buttons and mode panes hide, one
        // shared centered empty state remains.
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
        controller.view.layoutSubtreeIfNeeded()
        #expect(controller.testingEmptyStateVisible)
        #expect(controller.testingModeBarHidden)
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

        #expect(controller.testingEmptyStateVisible)
        #expect(controller.testingModeBarHidden)
    }

    @Test
    func openingPDFRestoresSidebarChrome() throws {
        let store = makeIsolatedDocumentStore()
        let controller = RightSidebarViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        #expect(controller.testingEmptyStateVisible)

        _ = try store.open(
            documentAt: TestPDFFixtures.makeBlankPDF(named: "right-chrome-restore")
        )

        #expect(controller.testingEmptyStateVisible == false)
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
        #expect(controller.testingEmptyStateVisible == false)

        _ = store.newBlankTab(in: store.defaultWindowID)

        #expect(controller.testingEmptyStateVisible)
        #expect(controller.testingModeBarHidden)
    }
}
