import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFPageOrganizerTests: XCTestCase {
    private func fixture() throws -> (MainWindowController, ReaderViewController) {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "organize",
            pages: ["Apple", "Berry", "Cedar", "Daisy", "Elm", "Fern"])
        _ = try store.open(documentAt: url)
        store.setLeftSidebarVisible(false)
        store.setRightSidebarVisible(false)
        let main = MainWindowController(documentStore: store)
        let window = try XCTUnwrap(main.window)
        window.alphaValue = 0
        window.setContentSize(.init(width: 840, height: 540))
        window.orderBack(nil)
        window.layoutIfNeeded()
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        return (main, split.readerViewController)
    }

    func testModifiedOverviewClickSelectsAndToolsKeepTheGridAlive() throws {
        let (main, reader) = try fixture()
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let doc = try XCTUnwrap(reader.pdfView.document)
        let grid = reader.overviewGridView
        main.setAllPagesOverviewActive(true)
        window.layoutIfNeeded()
        XCTAssertNil(grid.organizer)
        grid.pressPage(2, flags: .command)
        let tools = try XCTUnwrap(grid.organizer)
        XCTAssertEqual(tools.selection, [0, 2])
        grid.pressPage(4, flags: .shift)
        XCTAssertEqual(tools.selection, [2, 3, 4])
        grid.pressPage(3, flags: .command)
        XCTAssertEqual(tools.selection, [2, 4])
        window.layoutIfNeeded()
        XCTAssertTrue(grid.bounds.contains(tools.strip.frame))
        let extracted = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("extracted.pdf")
        try tools.extract(to: extracted)
        let clip = try XCTUnwrap(PDFDocument(url: extracted))
        XCTAssertEqual(clip.pageCount, 2)
        XCTAssertTrue(clip.page(at: 0)?.string?.contains("Cedar") == true)
        XCTAssertTrue(clip.page(at: 1)?.string?.contains("Elm") == true)
        XCTAssertFalse(try XCTUnwrap(main.documentStore.activeSession).isDirty)
        tools.move(before: 0)
        window.layoutIfNeeded()
        XCTAssertTrue(reader.isAllPagesOverviewActive)
        XCTAssertTrue(reader.pdfView.document === doc)
        XCTAssertTrue(doc.page(at: 0)?.string?.contains("Cedar") == true)
        XCTAssertEqual(tools.selection, [0, 1])
        tools.perform(.rotateRight)
        XCTAssertEqual(doc.page(at: 0)?.rotation, 90)
        XCTAssertEqual(doc.page(at: 1)?.rotation, 90)
        tools.perform(.delete)
        XCTAssertEqual(doc.pageCount, 4)
        XCTAssertEqual(tools.selection, [0])
        tools.perform(.undo)
        XCTAssertEqual(doc.pageCount, 6)
        XCTAssertEqual(tools.selection, [0, 1])
        tools.perform(.insertBlank)
        XCTAssertEqual(doc.pageCount, 7)
        XCTAssertEqual(tools.selection, [2])
        tools.perform(.done)
        XCTAssertFalse(main.isAllPagesOverviewActive)
        XCTAssertNil(grid.organizer)
        XCTAssertNil(tools.strip.superview)
        XCTAssertTrue(reader.pdfView.currentPage?.string?.contains("Apple") == true)
    }

    func testBothReadersRefreshAfterPageRemovalAndUndo() throws {
        let (main, reader) = try fixture()
        defer { main.close() }
        let store = main.documentStore
        let id = try XCTUnwrap(reader.displayedSessionID)
        let otherWindow = store.createWindow()
        try store.open(documentAt: XCTUnwrap(store.session(for: id)?.url), in: otherWindow)
        let other = MainWindowController(documentStore: store, windowID: otherWindow)
        defer { other.close() }
        let split = try XCTUnwrap(other.window?.contentViewController as? SplitViewController)
        other.window?.layoutIfNeeded()
        let second = split.readerViewController
        XCTAssertTrue(second.goToPage(4))
        main.organizePages()
        let tools = try XCTUnwrap(reader.overviewGridView.organizer)
        tools.select(1, modifiers: [])
        tools.perform(.delete)
        other.window?.layoutIfNeeded()
        XCTAssertEqual(second.pdfView.document?.pageCount, 5)
        XCTAssertEqual(second.pdfContainerView.pageCounterView.displayText, "4 / 5")
        XCTAssertTrue(second.undoLastHighlight())
        XCTAssertEqual(second.pdfView.document?.pageCount, 6)
        XCTAssertEqual(second.pdfContainerView.pageCounterView.displayText, "5 / 6")
        XCTAssertEqual(tools.selection, [1])
    }

    func testToolbarPreferencesApplyImmediatelyAndRetainSelection() throws {
        let (main, reader) = try fixture()
        defer { main.close() }
        let store = main.documentStore
        let window = try XCTUnwrap(main.window)
        XCTAssertNil(reader.readingTools)
        var config = store.appConfiguration
        config.layout.pdfToolbar.visibility = .always
        store.updateAppConfiguration(config)
        window.layoutIfNeeded()
        XCTAssertNotNil(reader.readingTools)
        main.setAllPagesOverviewActive(true)
        window.layoutIfNeeded()
        XCTAssertNil(reader.overviewGridView.organizer)
        XCTAssertNotNil(findView(identifier: "overviewTools", in: reader.overviewGridView))
        main.organizePages()
        XCTAssertNil(findView(identifier: "overviewTools", in: reader.overviewGridView))
        let tools = try XCTUnwrap(reader.overviewGridView.organizer)
        tools.select(3, modifiers: [.command])
        XCTAssertNil(reader.readingTools)
        for edge in PDFToolbarOptions.Edge.allCases {
            config.layout.pdfToolbar.edge = edge
            store.updateAppConfiguration(config)
            window.layoutIfNeeded()
            let frame = tools.strip.frame
            let grid = reader.overviewGridView
            XCTAssertEqual(grid.toolbarEdge, edge)
            XCTAssertTrue(grid.bounds.contains(frame))
            XCTAssertEqual(frame.height > frame.width, edge.isVertical)
            XCTAssertEqual(PDFToolStrip.nearestEdge(to: CGPoint(x: frame.midX, y: frame.midY), in: grid.bounds), edge)
            XCTAssertEqual(tools.selection, [0, 3])
        }
        config.layout.pdfToolbar.visibility = .hidden
        store.updateAppConfiguration(config)
        XCTAssertTrue(tools.strip.isHidden)
        XCTAssertNil(reader.overviewGridView.toolbarEdge)
        XCTAssertTrue(tools.isEnabled(.extract))
        tools.perform(.done)
        XCTAssertNil(reader.readingTools)
    }

    func testReadingOverviewAndOrganizingKeepIndependentControlsAndActions() throws {
        let (main, reader) = try fixture()
        defer { main.close() }
        let store = main.documentStore
        let window = try XCTUnwrap(main.window)
        let grid = reader.overviewGridView
        var config = store.appConfiguration
        config.layout.pdfToolbar.visibility = .always
        XCTAssertFalse(config.commandLayout[.readingToolbar].contains(.addPDFText))
        config.commandLayout[.readingToolbar] = [.mergePDFs, .zoomIn, .addPDFText]
        config.commandLayout[.overviewToolbar] = []
        config.commandLayout[.organizingToolbar] = [.deletePages, .rotatePagesRight]
        config.commandLayout[.organizerMenu] = [.rotatePagesRight, .deletePages]
        config.shortcuts.bindings[.rotatePagesRight] = KeyboardShortcut(key: "j", modifiers: [])
        store.updateAppConfiguration(config)
        window.layoutIfNeeded()
        let strip = try XCTUnwrap(reader.readingTools)
        let merge = try XCTUnwrap(findView(identifier: "tools.merge", in: strip))
        let zoom = try XCTUnwrap(findView(identifier: "tools.zoomIn", in: strip))
        XCTAssertLessThan(merge.frame.minX, zoom.frame.minX)
        XCTAssertTrue(try XCTUnwrap(findView(identifier: "tools.find", in: strip)).isHidden)
        let addText = try XCTUnwrap(findView(identifier: "tools.text", in: strip) as? NSButton)
        XCTAssertFalse(addText.isHidden)
        XCTAssertTrue(addText.sendAction(addText.action, to: addText.target))
        XCTAssertEqual(reader.pdfEditor?.tool, .text)
        reader.endPDFEditing()
        main.setAllPagesOverviewActive(true)
        window.layoutIfNeeded()
        XCTAssertNil(grid.toolbarEdge)
        XCTAssertFalse(reader.canPerformPDFCommand(.rotatePagesRight))
        config.commandLayout[.overviewToolbar] = [.toggleAllPagesOverview]
        store.updateAppConfiguration(config)
        window.layoutIfNeeded()
        XCTAssertEqual(grid.toolbarEdge, .bottom)
        XCTAssertFalse(try XCTUnwrap(findView(identifier: "overview.done", in: grid)).isHidden)

        main.organizePages()
        let organizer = try XCTUnwrap(grid.organizer)
        organizer.selectAll()
        let menu = try XCTUnwrap(organizer.menu(at: 0))
        XCTAssertEqual(menu.items.compactMap(\.boundCommand), [.rotatePagesRight, .deletePages])
        XCTAssertEqual(menu.items.first?.keyEquivalent, "j")
        XCTAssertFalse(try XCTUnwrap(menu.items.last).isEnabled)
        XCTAssertFalse(reader.canPerformPDFCommand(.deletePages))
        XCTAssertFalse(grid.handleKeyEvent(makeKeyEvent(characters: "j", window: window)))
        reader.performPDFCommand(.rotatePagesRight)
        XCTAssertEqual(reader.pdfView.document?.page(at: 1)?.rotation, 90)
        XCTAssertTrue(try XCTUnwrap(findView(identifier: "page.done", in: organizer.strip)).isHidden)
        config.commandLayout[.organizingToolbar] = []
        config.commandLayout[.organizerMenu] = []
        store.updateAppConfiguration(config)
        XCTAssertNil(grid.toolbarEdge)
        XCTAssertNil(organizer.menu(at: 0))
        reader.performPDFCommand(.finishOrganizing)
        XCTAssertFalse(reader.isAllPagesOverviewActive)
        XCTAssertFalse(reader.canPerformPDFCommand(.rotatePagesRight))
    }

    func testToolbarPreferencesRoundTripAndRejectInvalidValues() throws {
        let folder = try TestPDFFixtures.makeRootDirectory()
        let store = try AppConfigurationStore(fileURL: folder.appendingPathComponent("config.toml"))
        var config = try store.load()
        XCTAssertEqual(config.layout.pdfToolbar, PDFToolbarOptions(visibility: .automatic, edge: .bottom))
        for mode in PDFToolbarOptions.Visibility.allCases {
            for position in PDFToolbarOptions.Edge.allCases {
                config.layout.pdfToolbar = PDFToolbarOptions(visibility: mode, edge: position)
                try store.save(config)
                XCTAssertEqual(try store.load().layout.pdfToolbar, config.layout.pdfToolbar)
            }
        }
        XCTAssertThrowsError(try AppConfigurationParser().parse("[layout]\ntoolbar_position = \"middle\""))
        XCTAssertThrowsError(try AppConfigurationParser().parse("[layout]\ntoolbar_visibility = \"sometimes\""))
    }
}
