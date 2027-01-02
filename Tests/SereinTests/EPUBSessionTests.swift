import AppKit
import XCTest
@testable import Serein

@MainActor
final class EPUBSessionTests: XCTestCase {
    private func scrollActiveReader(in controller: MainWindowController) throws -> EPUBReader {
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 1450, height: 750))
        window.layoutIfNeeded()
        XCTAssertFalse(window.isVisible)
        let reader = try XCTUnwrap(controller.splitViewController.readerViewController.epubReader)
        let deadline = Date(timeIntervalSinceNow: 3)
        while reader.excerpt == nil, Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertNotNil(reader.excerpt)
        reader.contentView.scroll(to: NSPoint(x: 0, y: 1100))
        return reader
    }

    func testClosingTabImmediatelyAfterScrollingSavesVisiblePosition() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let text = String(repeating: "<p>A line of text in a long chapter.</p>", count: 300)
        let book = try store.open(documentAt: makeEPUB(chapters: [text]))
        let controller = MainWindowController(documentStore: store, windowID: store.defaultWindowID)
        defer { controller.window?.close() }
        let reader = try scrollActiveReader(in: controller)
        controller.requestCloseActiveSession()
        XCTAssertNil(store.session(for: book.id))
        XCTAssertGreaterThan(reader.position.offset, 0)
        let reopened = try store.open(documentAt: book.url)
        XCTAssertEqual(reopened.epubPosition, reader.position)
    }

    func testReplacingOnlyComparisonImmediatelyAfterScrollingCapturesPendingPosition() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let other = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "left"))
        let next = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "right"))
        let text = String(repeating: "<p>A line of text in a long chapter.</p>", count: 300)
        let book = try store.open(documentAt: makeEPUB(chapters: [text]))
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: id))
        store.activateTab(sessionID: other.id, in: id, targetPane: .primary)
        store.setFocusedPane(pane, in: id)
        let controller = MainWindowController(documentStore: store, windowID: id)
        defer { controller.window?.close() }
        let reader = try scrollActiveReader(in: controller)
        store.activateTab(sessionID: next.id, in: id)
        XCTAssertGreaterThan(reader.position.offset, 0)
        XCTAssertEqual(store.session(for: book.id)?.epubPosition, reader.position)
    }

    func testExitingSplitCommitsOnlyTheFocusedEPUBPositionAndScale() throws {
        let states = TestInMemoryReadingStateStore()
        let store = makeIsolatedDocumentStore(readingStateStore: states)
        let id = store.defaultWindowID
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>Start</p>", "<p>Next page</p>"]))
        let first = EPUBPosition(chapter: 0, offset: 2)
        let second = EPUBPosition(chapter: 1, offset: 4)
        store.updateEPUBPosition(first, scaleFactor: 1.1, for: book.id)
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: id))
        let copy = try XCTUnwrap(store.displayedSessionID(for: pane, in: id))
        store.updateEPUBPosition(second, scaleFactor: 1.5, for: copy)
        XCTAssertEqual(states.states[book.url]?.readingPosition, .epub(first))
        store.setSplitEnabled(false, in: id)
        XCTAssertEqual(states.states[book.url]?.readingPosition, .epub(second))
        store.closeActiveSession()
        let reopened = try store.open(documentAt: book.url)
        XCTAssertEqual(reopened.epubPosition, second)
        XCTAssertEqual(reopened.zoomScale, 1.5)
    }

    func testLastComparisonRetainsFurtherProgressWhenTabOrWindowCloses() throws {
        let url = try makeEPUB()
        for closeWindow in [false, true] {
            let store = makeIsolatedDocumentStore()
            let id = store.defaultWindowID
            _ = try store.open(documentAt: url)
            let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: id))
            XCTAssertTrue(store.closePane(.primary, in: id))
            let active = try XCTUnwrap(store.displayedSessionID(for: pane, in: id))
            let position = EPUBPosition(chapter: 0, offset: 3)
            store.updateEPUBPosition(position, scaleFactor: 1.35, for: active)
            if closeWindow { store.closeWindow(id: id) } else { store.closeActiveSession() }
            let reopened = try store.open(documentAt: url)
            XCTAssertEqual(reopened.epubPosition, position)
            XCTAssertEqual(reopened.zoomScale, 1.35)
        }
    }

    func testClosingLastComparisonBesideAnotherDocumentUpdatesTheOpenTab() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let other = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "other"))
        let book = try store.open(documentAt: makeEPUB())
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: id))
        let comparison = try XCTUnwrap(store.displayedSessionID(for: pane, in: id))
        store.activateTab(sessionID: other.id, in: id, targetPane: .primary)
        let position = EPUBPosition(chapter: 0, offset: 4)
        store.updateEPUBPosition(position, scaleFactor: 1.25, for: comparison)
        XCTAssertTrue(store.closePane(pane, in: id))
        XCTAssertEqual(store.activeSessionID, other.id)
        XCTAssertEqual(store.session(for: book.id)?.epubPosition, position)
        store.close(sessionID: book.id)
        let reopened = try store.open(documentAt: book.url)
        XCTAssertEqual(reopened.epubPosition, position)
        XCTAssertEqual(reopened.zoomScale, 1.25)
    }

    func testDroppingFocusedComparisonBesideSameBookKeepsBothViewports() throws {
        let store = makeIsolatedDocumentStore()
        let source = store.defaultWindowID
        let target = store.createWindow()
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>Start</p>", "<p>Next page</p>"]))
        let other = try store.open(documentAt: book.url, in: target)
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: source))
        let copy = try XCTUnwrap(store.displayedSessionID(for: pane, in: source))
        let moved = EPUBPosition(chapter: 1, offset: 6)
        let original = EPUBPosition(chapter: 0, offset: 3)
        store.updateEPUBPosition(moved, scaleFactor: 1.25, for: copy)
        store.updateEPUBPosition(original, scaleFactor: 1.5, for: other.id)
        XCTAssertTrue(store.dropSession(book.id, from: source, onto: .primary, zone: .right, in: target))
        XCTAssertTrue(store.sessions(in: source).isEmpty)
        XCTAssertEqual(store.sessions(in: target).map(\.id), [other.id])
        XCTAssertEqual(store.session(for: other.id)?.epubPosition, original)
        XCTAssertEqual(store.session(for: other.id)?.zoomScale, 1.5)
        let dropped = try XCTUnwrap(store.activeSession(in: target))
        XCTAssertEqual(dropped.tabSessionID, other.id)
        XCTAssertEqual(dropped.epubPosition, moved)
        XCTAssertEqual(dropped.zoomScale, 1.25)
    }

    func testMergingWindowsKeepsFocusedComparisonWithItsOwnTab() throws {
        let url = try makeEPUB()
        for closePrimary in [false, true] {
            let store = makeIsolatedDocumentStore()
            let source = store.defaultWindowID
            let target = store.createWindow()
            let book = try store.open(documentAt: url)
            let other = try store.open(documentAt: url, in: target)
            let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: source))
            let comparison = try XCTUnwrap(store.displayedSessionID(for: pane, in: source))
            let position = EPUBPosition(chapter: 0, offset: 4)
            store.updateEPUBPosition(position, scaleFactor: 1.25, for: comparison)
            if closePrimary { XCTAssertTrue(store.closePane(.primary, in: source)) }
            store.mergeAllWindows(into: target)
            XCTAssertEqual(store.activeSessionID(in: target), other.id)
            store.activateTab(sessionID: book.id, in: target)
            XCTAssertEqual(store.activeSessionID(in: target), comparison)
            XCTAssertEqual(store.activeSession(in: target)?.epubPosition, position)
            XCTAssertEqual(store.activeSession(in: target)?.zoomScale, 1.25)
            XCTAssertEqual(store.session(for: other.id)?.epubPosition, .start)
        }
    }
}
