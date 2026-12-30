import AppKit
import XCTest
@testable import Serein

@MainActor
final class BlankPageTests: XCTestCase {
    func testActionsAlignWithoutOverlapAndRenderSpaceAsSymbol() throws {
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
            XCTAssertLessThan(open.frame.maxY, recent.frame.minY)
            XCTAssertEqual(open.frame.minX, recent.frame.minX)
            XCTAssertEqual(open.frame.maxX, recent.frame.maxX)
            XCTAssertEqual(open.frame.midX, page.bounds.midX, accuracy: 1)
            let list = try XCTUnwrap(findDescendant(of: NSScrollView.self, in: page))
            XCTAssertGreaterThanOrEqual(list.frame.height, 24)
            XCTAssertEqual(list.frame.minX, open.frame.minX)
            XCTAssertEqual(list.frame.maxX, open.frame.maxX)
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

    func testRecentFileHidesUniqueFolderUntilHoverShowsDuplicateFolderAndSupportsKeyboardNavigation() throws {
        _ = NSApplication.shared
        let page = BlankPageView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        let unique = URL(fileURLWithPath: "/Volumes/Archive/Downloads/Attention.pdf")
        let dupA = URL(fileURLWithPath: "/Volumes/Archive/Summer/Proceedings.pdf")
        let dupB = URL(fileURLWithPath: "/Volumes/Archive/Winter/Proceedings.pdf")
        var activated: BlankPageView.Action?
        page.onAction = { activated = $0 }
        page.update(configuration: .default, recentURLs: [unique, dupA, dupB])
        page.layoutSubtreeIfNeeded()

        let uniqueRow = try XCTUnwrap(findAllDescendants(of: BlankPageButton.self, in: page).first { $0.command == .file(unique) })
        let uniqueName = try XCTUnwrap(findTextField(matching: unique.lastPathComponent, in: uniqueRow))
        let uniqueFolder = try XCTUnwrap(findTextField(matching: "Downloads", in: uniqueRow))
        XCTAssertTrue(uniqueFolder.isHidden)

        uniqueRow.mouseEntered(with: NSEvent())
        page.layoutSubtreeIfNeeded()
        XCTAssertFalse(uniqueFolder.isHidden)
        XCTAssertGreaterThan(uniqueFolder.frame.minX, uniqueName.frame.maxX)
        XCTAssertTrue(uniqueRow.hitTest(uniqueRow.convert(NSPoint(x: uniqueName.frame.midX, y: uniqueName.frame.midY), to: uniqueRow.superview)) === uniqueRow)
        uniqueRow.mouseExited(with: NSEvent())
        XCTAssertTrue(uniqueFolder.isHidden)

        let dupRow = try XCTUnwrap(findAllDescendants(of: BlankPageButton.self, in: page).first { $0.command == .file(dupA) })
        let dupFolder = try XCTUnwrap(findTextField(matching: "Summer", in: dupRow))
        XCTAssertFalse(dupFolder.isHidden)

        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                                  isARepeat: false, keyCode: 125))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                                   isARepeat: false, keyCode: 36))
        XCTAssertTrue(page.handleKeyEvent(down))
        XCTAssertEqual(page.selectedIndex, 0)
        XCTAssertTrue(page.handleKeyEvent(down))
        XCTAssertEqual(page.selectedIndex, 1)
        XCTAssertTrue(page.handleKeyEvent(enter))
        XCTAssertEqual(activated, .file(dupA))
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
        let count = try XCTUnwrap(findView(identifier: "blankPageRecentCount", in: root) as? NSSlider)
        func commands() -> [BlankPageView.Action] {
            findAllDescendants(of: BlankPageButton.self, in: reader.blankPage)
                .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.command)
        }
        XCTAssertEqual(commands(), [.open, .recent] + history.recentFiles.prefix(5).map(BlankPageView.Action.file))
        count.doubleValue = 8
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
        count.doubleValue = 0
        XCTAssertTrue(count.sendAction(count.action, to: count.target))
        XCTAssertEqual(commands(), [.open])
        XCTAssertEqual(store.recentDocumentURLs, history.recentFiles)
    }
}
