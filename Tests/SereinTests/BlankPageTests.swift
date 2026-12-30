import AppKit
import XCTest
@testable import Serein

@MainActor
final class BlankPageTests: XCTestCase {
    func testActionsShareOneLineInsideWordmarkAndRenderSpaceAsSymbol() throws {
        _ = NSApplication.shared
        let page = BlankPageView()
        page.update(configuration: .default, recentURLs: [URL(fileURLWithPath: "/Volumes/Archive/Paper.pdf")])
        let buttons = findAllDescendants(of: BlankPageButton.self, in: page)
        let open = try XCTUnwrap(buttons.first { $0.command == .open })
        let recent = try XCTUnwrap(buttons.first { $0.command == .recent })
        let keys = try XCTUnwrap(findDescendant(of: ShortcutSequenceView.self, in: recent))
        let images = findAllDescendants(of: NSImageView.self, in: keys)
        XCTAssertEqual(images.compactMap(\.image).count, 3)
        XCTAssertTrue(findAllDescendants(of: NSTextField.self, in: keys).isEmpty)
        for size in [NSSize(width: 320, height: 160), NSSize(width: 820, height: 550)] {
            page.setFrameSize(size)
            page.layoutSubtreeIfNeeded()
            XCTAssertEqual(open.frame.midY, recent.frame.midY)
            XCTAssertLessThan(open.frame.maxX, recent.frame.minX)
            let list = try XCTUnwrap(findDescendant(of: NSScrollView.self, in: page))
            XCTAssertGreaterThanOrEqual(list.frame.height, 24)
            for frame in [open.frame, recent.frame, list.frame] {
                XCTAssertGreaterThan(frame.minX, page.wordmark.frame.minX)
                XCTAssertLessThan(frame.maxX, page.wordmark.frame.maxX)
            }
        }
    }

    func testRecentFilesFollowOtherWindowsAndOpenInTheClickedWindow() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let app = AppDelegate()
        app.documentStore = store
        let main = app.makeWindowController(windowID: store.defaultWindowID)
        defer { main.close() }
        let root = try XCTUnwrap(main.window?.contentView)
        let page = try XCTUnwrap(findDescendant(of: BlankPageView.self, in: root))
        let other = store.createWindow()
        let url = try TestPDFFixtures.makeLabeledPDF(named: "recent-cross-window")
        try store.open(documentAt: url, in: other)
        let row = try XCTUnwrap(findAllDescendants(of: BlankPageButton.self, in: page).first { $0.command == .file(url) })
        XCTAssertNil(store.activeSession(in: main.windowID))
        row.performClick(nil)
        XCTAssertEqual(store.activeSession(in: main.windowID)?.url, url)
        XCTAssertTrue(page.isHidden)
        store.newBlankTab()
        XCTAssertFalse(page.isHidden)
    }

    func testRecentFileShowsDirectoryOnlyOnHoverAndKeepsTheNameClickable() throws {
        _ = NSApplication.shared
        let page = BlankPageView(frame: NSRect(x: 0, y: 0, width: 320, height: 170))
        let url = URL(fileURLWithPath: "/Volumes/Archive/Summer/Proceedings.pdf")
        page.update(configuration: .default, recentURLs: [url])
        page.layoutSubtreeIfNeeded()
        let row = try XCTUnwrap(findAllDescendants(of: BlankPageButton.self, in: page).first { $0.command == .file(url) })
        let name = try XCTUnwrap(findTextField(matching: url.lastPathComponent, in: row))
        let path = try XCTUnwrap(findTextField(matching: url.deletingLastPathComponent().path, in: row))
        XCTAssertTrue(path.isHidden)
        row.mouseEntered(with: NSEvent())
        page.layoutSubtreeIfNeeded()
        XCTAssertFalse(path.isHidden)
        XCTAssertGreaterThan(path.frame.width, 0)
        XCTAssertGreaterThan(path.frame.minX, name.frame.maxX)
        XCTAssertTrue(row.hitTest(row.convert(NSPoint(x: name.frame.midX, y: name.frame.midY), to: row.superview)) === row)
        row.mouseExited(with: NSEvent())
        XCTAssertTrue(path.isHidden)
    }

    func testSettingsChangeListImmediatelyWithoutClearingHistory() throws {
        _ = NSApplication.shared
        let history = TestInMemoryRecentFilesStore()
        history.recentFiles = (0..<12).map { URL(fileURLWithPath: "/tmp/\($0).pdf") }
        let store = makeIsolatedDocumentStore(recentFilesStore: history)
        let reader = ReaderViewController(documentStore: store, windowID: store.defaultWindowID)
        reader.loadViewIfNeeded()
        let settings = SettingsWindowController(configuration: .default) { store.updateAppConfiguration($0) }
        defer { settings.close() }
        let root = try XCTUnwrap(settings.window?.contentView)
        let toggle = try XCTUnwrap(findView(identifier: "showBlankPageActions", in: root) as? SettingsSwitch)
        let count = try XCTUnwrap(findView(identifier: "blankPageRecentCount", in: root) as? NSPopUpButton)
        func commands() -> [BlankPageView.Action] {
            findAllDescendants(of: BlankPageButton.self, in: reader.blankPage)
                .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.command)
        }
        XCTAssertEqual(commands(), [.open, .recent] + history.recentFiles.prefix(5).map(BlankPageView.Action.file))
        count.selectItem(at: 8)
        XCTAssertTrue(count.sendAction(count.action, to: count.target))
        settings.sync(configuration: store.appConfiguration)
        XCTAssertEqual(commands().count, 10)
        XCTAssertTrue(toggle.activate())
        settings.sync(configuration: store.appConfiguration)
        XCTAssertTrue(commands().isEmpty)
        XCTAssertFalse(count.isEnabled)
        XCTAssertTrue(reader.testingWordmarkIsVisible)
        XCTAssertTrue(toggle.activate())
        settings.sync(configuration: store.appConfiguration)
        XCTAssertEqual(commands().count, 10)
        count.selectItem(at: 0)
        XCTAssertTrue(count.sendAction(count.action, to: count.target))
        XCTAssertEqual(commands(), [.open])
        XCTAssertEqual(store.recentDocumentURLs, history.recentFiles)
    }
}
