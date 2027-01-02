import AppKit
import XCTest
@testable import Serein

@MainActor
final class WindowContextCommandTests: XCTestCase {
    func testEPUBOffersDocumentCommandsWithoutPDFTools() throws {
        let app = NSApplication.shared
        let savedMenu = app.mainMenu, savedWindows = app.windowsMenu
        let store = makeIsolatedDocumentStore()
        let pdf = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "menu"))
        let otherPDF = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "second-menu"))
        let book = try store.open(documentAt: makeEPUB())
        let controller = MainWindowController(documentStore: store)
        let delegate = AppDelegate()
        defer {
            NotificationCenter.default.removeObserver(delegate)
            controller.close()
            app.mainMenu = savedMenu
            app.windowsMenu = savedWindows
        }
        delegate.installMenuForTesting(documentStore: store, controllers: [controller])
        let id = controller.windowID
        store.selectSessions([pdf.id, book.id], in: id)
        XCTAssertEqual(store.selectedPDFSessionIDs(in: id), [pdf.id])
        XCTAssertEqual(OpenTabsPaletteItem(session: book, isActive: true).compactPageText, "§ 1")
        let palette = delegate.availableCommandPaletteCommands(targetWindowID: id)
        let commands = Set(palette.map(\.command))
        let common: Set<ShortcutCommand> = [
            .showOutline, .showSearch, .findInDocument, .findAllOpen, .openWith, .openContainingFolder,
            .copyCurrentPDFPath, .shareDocument, .zoomIn, .zoomOut, .pageDown, .goToFirstPage, .gotoPage,
            .moveCurrentPDFToNewWindow, .toggleImmersiveMode, .toggleNightMode, .toggleReadingFocus,
        ]
        XCTAssertTrue(common.isSubset(of: commands), "Missing \(common.subtracting(commands))")
        let pdfOnly: Set<ShortcutCommand> = [
            .showPages, .showAnnotations, .editPDF, .mergePDFs, .organizePages, .saveAnnotations,
            .printDocument, .sendCurrentPDFToCodex, .copyCurrentPageAsImage, .exportCleanCopy,
            .exportHighlights, .toggleAllPagesOverview, .toggleRightSidebarMode, .fitWidth, .book,
            .startContinuousReading, .toggleContinuousReading,
        ]
        XCTAssertTrue(commands.isDisjoint(with: pdfOnly), "Unexpected \(commands.intersection(pdfOnly))")
        store.selectSessions([pdf.id, otherPDF.id, book.id], in: id)
        XCTAssertEqual(store.selectedPDFSessionIDs(in: id), [pdf.id, otherPDF.id])
        XCTAssertTrue(delegate.availableCommandPaletteCommands(targetWindowID: id).contains { $0.command == .mergePDFs })
        store.selectSessions([pdf.id, book.id], in: id)
        XCTAssertEqual(palette.first { $0.command == .gotoPage }?.title, L10n.text("Go to Section…", "跳转到分节…"))
        delegate.withCommandWindowContext(id) {
            XCTAssertEqual(delegate.currentPublicDocumentSession()?.id, book.id)
            XCTAssertNil(delegate.currentPageImageSession())
            XCTAssertNil(delegate.currentPDFShareContext())
            let handlers = delegate.shortcutHandlerMap()
            for command: ShortcutCommand in [.editPDF, .organizePages, .toggleAllPagesOverview, .book, .showPages] {
                handlers[command]?()
            }
            XCTAssertNil(controller.pdfEditor)
            XCTAssertFalse(controller.isAllPagesOverviewActive)
            XCTAssertEqual(store.activeSession(in: id)?.displayMode, book.displayMode)
            XCTAssertNotEqual(store.rightSidebarMode(in: id), .pages)
            XCTAssertFalse(store.isPDFDocumentLoaded(for: book.id))
            store.activateTab(sessionID: pdf.id, in: id)
            XCTAssertTrue(controller.canPerformWindowCommand(.showPages))
            XCTAssertEqual(delegate.currentPageImageSession()?.id, pdf.id)
            let pdfPalette = delegate.availableCommandPaletteCommands(targetWindowID: id)
            XCTAssertEqual(pdfPalette.first { $0.command == .gotoPage }?.title, ShortcutCommand.gotoPage.menuTitle)
        }
    }

    private func click(in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }

    func testBothTabStylesUseLiveMenuOrderWithoutLosingClickedPDF() throws {
        _ = NSApplication.shared
        for mode in [TabPresentationMode.verticalSidebar, .horizontalTitlebar] {
            let store = makeIsolatedDocumentStore()
            let first = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "menu-target"))
            let second = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "menu-current"))
            store.setTabPresentationMode(mode)
            store.selectSessions([first.id, second.id], in: store.defaultWindowID)
            let controller = MainWindowController(documentStore: store)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            let split = controller.splitViewController
            let tab = try XCTUnwrap(mode == .verticalSidebar
                ? split.verticalTabsViewController.tabItemView(for: first.id)
                : split.titlebarTabsController.tabItemView(for: first.id))
            controller.installOpenWithMenuProvider { _, _ in
                XCTFail("A hidden menu should not enumerate external applications")
                return nil
            }
            var revealed: UUID?
            controller.installRevealInFinderHandler { sessionID, _ in revealed = sessionID }
            var config = store.appConfiguration
            config.commandLayout[.tabMenu] = [.startContinuousReading, .mergePDFs, .openContainingFolder]
            config.shortcuts.bindings[.startContinuousReading] = KeyboardShortcut(key: "k", modifiers: [.option])
            store.updateAppConfiguration(config)
            let menu = try XCTUnwrap(tab.menu(for: click(in: window)))
            let actions = menu.items.filter { !$0.isSeparatorItem }
            XCTAssertEqual(actions.compactMap(\.boundCommand), [.startContinuousReading, .mergePDFs, .openContainingFolder])
            XCTAssertEqual(actions.first?.keyEquivalent, "k")
            XCTAssertEqual(actions.first?.keyEquivalentModifierMask, .option)
            XCTAssertEqual(actions.dropFirst().first?.identifier?.rawValue, "mergeSelectedPDFs")
            menu.performActionForItem(at: try XCTUnwrap(menu.items.indices.last))
            XCTAssertEqual(revealed, first.id)
            controller.performWindowCommand(.startContinuousReading)
            XCTAssertEqual(store.continuousReadingSessionIDs(in: controller.windowID), [first.id, second.id])
            controller.performWindowCommand(.exitContinuousReading)
            XCTAssertFalse(controller.canPerformWindowCommand(.exitContinuousReading))
        }
    }

    func testReorderedNavigatorAndDocumentMenusStillOperateOnTheirWindow() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let id = store.createWindow(copyingFrom: store.defaultWindowID)
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "navigator-commands"), in: id)
        let controller = MainWindowController(documentStore: store, windowID: id)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let button = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
        let documents = try XCTUnwrap(documentSidebarButton(in: window))
        var config = store.appConfiguration
        config.commandLayout[.navigatorMenu] = [.showAnnotations, .showPages]
        config.commandLayout[.documentsMenu] = [.moveTabsToOtherSide]
        store.updateAppConfiguration(config)
        store.setRightSidebarVisible(false, in: id)
        let menu = try XCTUnwrap(button.menu(for: click(in: window)))
        XCTAssertEqual(menu.items.map(\.title), [RightSidebarMode.annotations.label, RightSidebarMode.pages.label])
        menu.performActionForItem(at: 0)
        XCTAssertTrue(store.isRightSidebarVisible(in: id))
        XCTAssertEqual(store.rightSidebarMode(in: id), .annotations)
        store.setStacksSidebars(true, in: id)
        let placement = try XCTUnwrap(documents.menu(for: click(in: window)))
        XCTAssertEqual(placement.numberOfItems, 1)
        placement.performActionForItem(at: 0)
        XCTAssertFalse(store.stacksSidebars(in: id))
        controller.performWindowCommand(.moveNavigatorToOtherSide)
        XCTAssertEqual(store.navigatorPosition(in: id), .left)
        XCTAssertEqual(store.navigatorPosition(in: store.defaultWindowID), .right)
    }

    func testSplitMenuAndShortcutsStayWithinCurrentLayout() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let pdf = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "split-commands"))
        store.setLeftSidebarVisible(false, in: id)
        store.setRightSidebarVisible(false, in: id)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        controller.window?.setContentSize(.init(width: 900, height: 600))
        controller.window?.layoutIfNeeded()
        XCTAssertFalse(controller.canPerformWindowCommand(.closePane))
        XCTAssertTrue(controller.splitCurrentPDF(layout: .sideBySide))
        let original = try XCTUnwrap(store.readerLayout(in: id))
        guard case let .split(splitID, _, _, _, _) = original else { return XCTFail("Expected split") }
        let container = controller.splitViewController.readerViewController.pdfContainerView
        var config = store.appConfiguration
        config.commandLayout[.splitMenu] = [.closePane, .equalizeSplit]
        store.updateAppConfiguration(config)
        store.updateSplitRatio(0.6, splitID: splitID, in: id)
        let menu = try XCTUnwrap(container.testingStatusBarContextMenu)
        XCTAssertEqual(menu.items.compactMap(\.boundCommand), [.closePane, .equalizeSplit])
        menu.performActionForItem(at: try XCTUnwrap(menu.items.indices.last))
        XCTAssertEqual(store.readerLayout(in: id), original)
        controller.toggleReaderPaneZoom()
        XCTAssertNil(container.testingStatusBarContextMenu)
        XCTAssertFalse(controller.canPerformWindowCommand(.closePane))
        controller.toggleReaderPaneZoom()
        controller.performWindowCommand(.closePane)
        XCTAssertFalse(store.isSplitEnabled(in: id))
        XCTAssertEqual(store.sessions(in: id).map(\.id), [pdf.id])
    }
}
