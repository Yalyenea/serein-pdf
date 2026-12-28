import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class NavigatorLayoutTests: XCTestCase {
    func testWindowPlacementAndSearchRestoreIndependently() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(persistence: persistence)
        let id = store.defaultWindowID
        let first = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "navigator"))
        store.setNavigatorPosition(.left, in: id)
        store.setStacksSidebars(true, in: id)
        store.setStackedTabsFraction(0.42, in: id)
        let other = store.createWindow(copyingFrom: id)
        XCTAssertEqual(store.navigatorPosition(in: other), .left)
        store.setNavigatorPosition(.right, in: other)
        store.setStacksSidebars(false, in: other)
        store.setRightSidebarVisible(false)
        store.setRightSidebarMode(.annotations, in: id)
        for query in ["a", "ab"] { store.updateSearch(query: query, scope: .currentDocument, in: id) }
        XCTAssertTrue(store.isRightSidebarVisible)
        XCTAssertEqual(store.rightSidebarMode(in: id), .search)
        let persisted = try XCTUnwrap(persistence.state)
        persistence.state = try JSONDecoder().decode(PersistedDocumentStoreState.self, from: JSONEncoder().encode(persisted))
        let restored = makeIsolatedDocumentStore(persistence: persistence)
        try restored.restorePersistedState()
        XCTAssertTrue(restored.stacksSidebars(in: id))
        XCTAssertFalse(restored.stacksSidebars(in: other))
        XCTAssertEqual(restored.navigatorPosition(in: id), .left)
        XCTAssertEqual(restored.navigatorPosition(in: other), .right)
        XCTAssertEqual(restored.windowWorkspace(for: id)?.stackedTabsFraction, 0.42)
        restored.clearSearch(in: id)
        XCTAssertFalse(restored.isRightSidebarVisible)
        XCTAssertEqual(restored.rightSidebarMode(in: id), .annotations)
        store.activateTab(sessionID: first.id, in: id)
        XCTAssertFalse(store.isRightSidebarVisible)
        XCTAssertEqual(store.rightSidebarMode(in: id), .annotations)
        store.updateSearch(query: "term", scope: .allOpen, in: id)
        store.setRightSidebarMode(.pages, in: id)
        store.updateSearch(query: "term2", scope: .allOpen, in: id)
        store.clearSearch(in: id)
        XCTAssertTrue(store.isRightSidebarVisible)
        XCTAssertEqual(store.rightSidebarMode(in: id), .pages)
    }

    private func makeWindow() throws -> MainWindowController {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let pdf = try ProcessInfo.processInfo.environment["SEREIN_SIDEBAR_QA_PDF"].map { URL(fileURLWithPath: $0) }
            ?? TestPDFFixtures.makeBlankPDF(named: "layout", pageCount: 6)
        _ = try store.open(documentAt: pdf)
        store.updateSidebarWidths(left: 184, right: 210, in: store.defaultWindowID)
        let controller = MainWindowController(documentStore: store)
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(.init(width: 1100, height: 640))
        window.layoutIfNeeded()
        return controller
    }

    func testMirroringStacksAndTitlebarGeometry() throws {
        let controller = try makeWindow()
        defer { controller.close() }
        let id = controller.windowID
        let store = controller.documentStore
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let tabs = split.verticalTabsViewController.view
        let navigator = split.rightSidebarViewController.view
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let navigationButton = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
        let tabsButton = try XCTUnwrap(documentSidebarButton(in: window))
        let content = split.readerWorkspaceViewController.view
        func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
        for position in [NavigatorPosition.left, .right] {
            store.setNavigatorPosition(position, in: id)
            window.layoutIfNeeded()
            let left = position == .left
            XCTAssertEqual(frame(navigator).width, 210, accuracy: 1)
            XCTAssertEqual(frame(tabs).width, 184, accuracy: 1)
            XCTAssertEqual(frame(navigator).midX < frame(content).midX, left)
            XCTAssertEqual(frame(tabs).midX > frame(content).midX, left)
            XCTAssertEqual(frame(navigationButton).midX < frame(tabsButton).midX, left)
            XCTAssertNotNil(findView(identifier: "rightSidebarModes", in: left ? navigator : chrome))
            store.setStacksSidebars(true, in: id)
            window.layoutIfNeeded()
            let stack = try XCTUnwrap(findView(identifier: "stackedSidebars", in: split.view) as? ReaderSplitHostView)
            XCTAssertEqual(frame(tabs).minX, frame(navigator).minX, accuracy: 1)
            XCTAssertEqual(frame(tabs).width, 210, accuracy: 1)
            XCTAssertGreaterThan(frame(tabs).minY, frame(navigator).maxY)
            XCTAssertEqual(frame(content).width, 889, accuracy: 2)
            let initial = tabs.frame.height
            stack.onResetRatio?(id)
            window.layoutIfNeeded()
            XCTAssertEqual(tabs.frame.height, (content.bounds.height - stack.dividerThickness) / 2, accuracy: 1)
            XCTAssertGreaterThan(initial, 85)
            let moved = tabs.frame.height
            controller.toggleDocumentSidebar()
            window.layoutIfNeeded()
            XCTAssertEqual(frame(navigator).height, content.bounds.height, accuracy: 1)
            controller.toggleDocumentSidebar()
            window.layoutIfNeeded()
            XCTAssertEqual(tabs.frame.height, moved, accuracy: 1)
            controller.chooseTabPresentationMode(.horizontalTitlebar)
            window.layoutIfNeeded()
            XCTAssertTrue(tabsButton.isHidden)
            XCTAssertEqual(frame(navigator).midX < frame(content).midX, left)
            XCTAssertFalse(frame(navigationButton).intersects(frame(split.titlebarTabsController.view)))
            store.setStacksSidebars(false, in: id)
            controller.chooseTabPresentationMode(.verticalSidebar)
            window.layoutIfNeeded()
            XCTAssertEqual(frame(tabs).width, 184, accuracy: 1)
        }
    }

    func testFindBarRestoresScrolledThumbnails() throws {
        let controller = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let store = controller.documentStore
        let id = controller.windowID
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "scrolled-pages", pageCount: 45))
        store.setRightSidebarMode(.pages, in: id)
        window.layoutIfNeeded()
        let thumbnails = split.rightSidebarViewController.pagesGrid
        let scroll = try XCTUnwrap(findDescendant(of: NSScrollView.self, in: thumbnails))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 480))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertEqual(scroll.contentView.bounds.minY, 480, accuracy: 1)
        controller.showFindBar()
        store.updateSearch(query: "word", scope: .currentDocument, in: id)
        XCTAssertFalse(thumbnails.testingHasDocument)
        controller.hideFindBar()
        window.layoutIfNeeded()
        XCTAssertEqual(store.rightSidebarMode(in: id), .pages)
        XCTAssertEqual(scroll.contentView.bounds.minY, 480, accuracy: 1)
    }

    func testContextMenusChangePlacementAndOpenSelectedPanel() throws {
        let controller = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let button = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
        let documents = try XCTUnwrap(documentSidebarButton(in: window))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(button.menu(for: event))
        menu.performActionForItem(at: menu.numberOfItems - 1)
        XCTAssertEqual(controller.documentStore.navigatorPosition(in: controller.windowID), .left)
        controller.toggleRightSidebar()
        menu.performActionForItem(at: RightSidebarMode.annotations.rawValue)
        XCTAssertTrue(controller.documentStore.isRightSidebarVisible)
        XCTAssertEqual(controller.documentStore.rightSidebarMode(in: controller.windowID), .annotations)
        let placement = try XCTUnwrap(documents.menu(for: event))
        placement.performActionForItem(at: 1)
        XCTAssertEqual(controller.documentStore.tabPresentationMode, .horizontalTitlebar)
    }

    func testPreviewBorrowsTheHiddenListWithoutMovingTheReader() throws {
        let controller = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let store = controller.documentStore
        let id = controller.windowID
        let sessionID = try XCTUnwrap(store.activeSessionID(in: id))
        for stacked in [false, true] {
            store.setStacksSidebars(stacked, in: id)
            store.setLeftSidebarVisible(false)
            window.layoutIfNeeded()
            let reader = split.readerWorkspaceViewController.view
            let before = reader.frame
            let scale = split.readerViewController.pdfView.scaleFactor
            split.documentPreview.present(in: split)
            window.layoutIfNeeded()
            XCTAssertEqual(reader.frame, before)
            XCTAssertEqual(split.readerViewController.pdfView.scaleFactor, scale)
            XCTAssertEqual(split.splitView.arrangedSubviews.count, 3)
            let row = try XCTUnwrap(split.verticalTabsViewController.tabItemView(for: sessionID))
            XCTAssertTrue(row.isDescendant(of: split.documentPreview))
            XCTAssertFalse(row.visibleRect.isEmpty)
            store.activateTab(sessionID: sessionID, in: id)
            XCTAssertNil(split.documentPreview.superview)
            XCTAssertFalse(store.isLeftSidebarVisible)
            split.documentPreview.present(in: split)
            controller.toggleDocumentSidebar()
            window.layoutIfNeeded()
            XCTAssertNil(split.documentPreview.superview)
            XCTAssertTrue(split.verticalTabsViewController.view.isDescendant(of: split.splitView))
        }
    }

    func testImmersiveTabPreviewRevealsItsMaterialOnlyWhileBorrowingTheList() throws {
        let controller = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let list = try XCTUnwrap(split.verticalTabsViewController.view as? SidebarMaterialView)
        var config = controller.documentStore.appConfiguration
        config.layout.glassEnabled = true
        controller.documentStore.updateAppConfiguration(config)
        controller.toggleImmersiveMode()
        window.layoutIfNeeded()
        XCTAssertTrue(controller.isImmersiveModeEnabled)
        XCTAssertGreaterThan(list.tintAlpha, 0)
        split.documentPreview.present(in: split)
        XCTAssertEqual(list.tintAlpha, 0)
        if #available(macOS 26, *) {
            XCTAssertTrue(split.documentPreview.subviews.contains { $0 is NSGlassEffectView })
        }
        split.documentPreview.dismiss()
        XCTAssertGreaterThan(list.tintAlpha, 0)
    }
}
