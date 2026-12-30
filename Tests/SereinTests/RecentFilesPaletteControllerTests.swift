import AppKit
import XCTest
@testable import Serein

@MainActor
final class RecentFilesPaletteControllerTests: XCTestCase {
    func testBorderlessPaletteRetainsEditingAcrossGlassChangesAndClosesFromMenu() throws {
        _ = NSApplication.shared
        let controller = RecentFilesPaletteController { _ in XCTFail("Closing the panel must not open a PDF") }
        defer { controller.close() }
        controller.show(with: [URL(fileURLWithPath: "/tmp/alpha.pdf")], relativeTo: nil)
        let panel = try XCTUnwrap(controller.window as? CompactPalettePanel)
        XCTAssertFalse(panel.styleMask.contains(.titled))
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        editor.insertText("alpha", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        for enabled in [true, false] {
            panel.usesGlass = enabled
            controller.refreshChromeColors()
            XCTAssertTrue(panel.firstResponder === editor)
            XCTAssertEqual(editor.string, "alpha")
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 2))
            if #available(macOS 26, *) {
                XCTAssertEqual(panel.surface.subviews.compactMap { $0 as? NSGlassEffectView }.count, enabled ? 1 : 0)
            }
        }
        panel.performClose(nil)
        XCTAssertFalse(panel.isVisible)
    }

    func testSplitShortcutsPassSingleURLAndRequestedDirectionFromQuery() {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: "/tmp/split.pdf")
        var splits: [(URL, ReaderSplitLayout)] = []
        let controller = RecentFilesPaletteController(onSplitURL: { splits.append(($0, $1)) }) { _ in
            XCTFail("Split must not use normal opening")
        }
        defer { controller.close() }
        let cases: [(NSEvent.ModifierFlags, ReaderSplitLayout)] = [([.option], .sideBySide), ([.option, .shift], .stacked)]
        for (flags, expected) in cases {
            controller.show(with: [url], relativeTo: nil)
            XCTAssertTrue(controller.testingHandlePanelKeyEvent(makeKeyEvent(
                characters: "\r", keyCode: 36, modifierFlags: flags, window: controller.window
            )))
            XCTAssertEqual(splits.last?.0, url)
            XCTAssertEqual(splits.last?.1, expected)
            XCTAssertFalse(controller.window?.isVisible == true)
        }
        XCTAssertEqual(splits.count, 2)
    }

    func testMultipleMarkedFilesDisableSplitButKeepBatchOpen() {
        _ = NSApplication.shared
        let urls = ["a", "b"].map { URL(fileURLWithPath: "/tmp/\($0).pdf") }
        var opened: [URL] = []
        let controller = RecentFilesPaletteController(onSplitURL: { _, _ in XCTFail("Multi-file split must be disabled") }) { opened = $0 }
        defer { controller.close() }
        controller.show(with: urls, relativeTo: nil)
        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(makeKeyEvent(
            characters: String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, window: controller.window
        )))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)))
        XCTAssertTrue(controller.testingHandlePanelKeyEvent(makeKeyEvent(
            characters: "\r", keyCode: 36, modifierFlags: [.option], window: controller.window
        )))
        XCTAssertTrue(controller.testingFooter.contains("Select one file"))
        XCTAssertTrue(controller.window?.isVisible == true)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(controller.testingHandlePanelKeyEvent(makeKeyEvent(characters: "\r", keyCode: 36, window: controller.window)))
        XCTAssertEqual(opened, urls)
    }

    func testConfiguredSplitKeyReplacesDefaultAndPreservesDirection() {
        _ = NSApplication.shared
        var direction: ReaderSplitLayout?
        let controller = RecentFilesPaletteController(onSplitURL: { _, layout in direction = layout }) { _ in }
        controller.configureSplitShortcuts(right: nil, down: KeyboardShortcut(key: "d", modifiers: [.command, .option]))
        controller.show(with: [URL(fileURLWithPath: "/tmp/custom-key.pdf")], relativeTo: nil)
        defer { controller.close() }
        XCTAssertFalse(controller.testingHandlePanelKeyEvent(makeKeyEvent(
            characters: "\r", keyCode: 36, modifierFlags: [.option], window: controller.window
        )))
        XCTAssertTrue(controller.testingHandlePanelKeyEvent(makeKeyEvent(
            characters: "d", keyCode: 2, modifierFlags: [.command, .option], window: controller.window
        )))
        XCTAssertEqual(direction, .stacked)
    }

    func testMarkedQueryTextRetainsEnterAndEscapeForInputMethod() throws {
        _ = NSApplication.shared
        let controller = RecentFilesPaletteController { _ in XCTFail("Composing text must not open a PDF") }
        defer { controller.close() }
        controller.show(with: [URL(fileURLWithPath: "/tmp/recent.pdf")], relativeTo: nil)
        let editor = try XCTUnwrap(controller.window?.firstResponder as? NSTextView)
        editor.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        for (characters, keyCode) in [("\r", UInt16(36)), ("\u{1b}", UInt16(53))] {
            XCTAssertFalse(controller.testingHandlePanelKeyEvent(
                makeKeyEvent(characters: characters, keyCode: keyCode, window: controller.window)
            ))
        }
        XCTAssertFalse(controller.testingHandleQueryCommand(#selector(NSResponder.insertNewline(_:))))
        XCTAssertFalse(controller.testingHandleQueryCommand(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(controller.window?.isVisible == true)
    }

    func testReturningToQueryAppendsAfterEntireUnicodeText() {
        _ = NSApplication.shared
        let controller = RecentFilesPaletteController { _ in }
        defer { controller.close() }
        controller.show(with: [URL(fileURLWithPath: "/tmp/😀a.pdf")], relativeTo: nil)
        controller.testingSetQuery("😀")
        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(
            makeKeyEvent(characters: "a", keyCode: 0, window: controller.window)
        ))
        XCTAssertEqual(controller.testingQuery, "😀a")
    }

    func testEscapeFromReaderClosesUnfocusedRecentPanelAndThenReturnsToReader() throws {
        _ = NSApplication.shared
        let reader = ReaderShortcutWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                          styleMask: [.titled], backing: .buffered, defer: false)
        var readerKeys: [UInt16] = []
        reader.plainShortcutHandler = { event, _ in readerKeys.append(event.keyCode); return true }
        let controller = RecentFilesPaletteController { _ in XCTFail("Escape must not open a PDF") }
        defer { controller.close(); reader.orderOut(nil) }
        for _ in 0..<2 {
            controller.show(with: [], relativeTo: reader)
            controller.window?.resignKey()
            reader.makeKeyAndOrderFront(nil)
            XCTAssertFalse(try XCTUnwrap(controller.window).isKeyWindow)
            XCTAssertTrue(controller.window?.isVisible == true)

            NSApp.sendEvent(makeKeyEvent(characters: "x", keyCode: 7, window: reader))
            XCTAssertEqual(readerKeys.last, 7)
            XCTAssertTrue(controller.window?.isVisible == true)

            let before = readerKeys.count
            NSApp.sendEvent(makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: reader))
            XCTAssertFalse(controller.window?.isVisible == true)
            XCTAssertEqual(readerKeys.count, before)

            NSApp.sendEvent(makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: reader))
            XCTAssertEqual(readerKeys.count, before + 1)
            XCTAssertEqual(readerKeys.last, 53)
        }
    }

    func testClickingOutsidePanelClosesItWhileClickingInsideKeepsItOpen() throws {
        _ = NSApplication.shared
        let reader = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let controller = RecentFilesPaletteController { _ in XCTFail("Dismissing by outside click must not open a PDF") }
        defer { controller.close(); reader.orderOut(nil) }

        controller.show(with: [URL(fileURLWithPath: "/tmp/recent-outside.pdf")], relativeTo: reader)
        let panel = try XCTUnwrap(controller.window)
        XCTAssertTrue(panel.isVisible)

        let insideClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        NSApp.sendEvent(insideClick)
        XCTAssertTrue(panel.isVisible)

        let outsideClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 50, y: 50),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: reader.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ))
        NSApp.sendEvent(outsideClick)
        XCTAssertFalse(panel.isVisible)
    }

    func testEscapeClosesPanelThroughKeyEquivalentWithEitherFocus() throws {
        _ = NSApplication.shared
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        defer { controller.close() }
        for focusList in [false, true] {
            controller.show(with: [URL(fileURLWithPath: "/tmp/recent-escape.pdf")], relativeTo: nil)
            if focusList {
                XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
                XCTAssertTrue(controller.testingResultsTableIsFirstResponder)
                _ = controller.testingHandleResultsKeyEvent(makeKeyEvent(characters: " ", keyCode: 49, window: controller.window))
            }
            let window = try XCTUnwrap(controller.window)
            XCTAssertTrue(window.performKeyEquivalent(with: makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: window)))
            XCTAssertFalse(window.isVisible)
            XCTAssertTrue(openedURLs.isEmpty)
        }
        controller.show(with: [], relativeTo: nil)
        let window = try XCTUnwrap(controller.window)
        window.makeFirstResponder(window.contentView)
        window.cancelOperation(nil)
        XCTAssertFalse(window.isVisible)
    }

    func testThemeRefreshPreservesQueryAndMarkedFilesAcrossPanelReuse() throws {
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        let previousTheme = ThemeManager.shared.selection
        defer {
            app.appearance = previousAppearance
            ThemeManager.shared.apply(light: previousTheme.light, dark: previousTheme.dark)
        }
        app.appearance = NSAppearance(named: .aqua)
        ThemeManager.shared.apply(light: .normal, dark: .normal)
        let first = URL(fileURLWithPath: "/tmp/alpha-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/alpha-second.pdf")
        let controller = RecentFilesPaletteController { _ in }
        defer { controller.close() }
        controller.show(with: [first, second], relativeTo: nil)
        controller.testingSetQuery("alpha")
        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(
            makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)
        ))
        let content = try XCTUnwrap(controller.window?.contentView)
        let originalBackground = try XCTUnwrap(content.layer?.backgroundColor)

        ThemeManager.shared.apply(light: .rosePineDawn, dark: .rosePineMoon)
        controller.refreshChromeColors()

        XCTAssertNotEqual(content.layer?.backgroundColor, originalBackground)
        XCTAssertEqual(controller.testingQuery, "alpha")
        XCTAssertEqual(controller.testingSelectedURLs, [first])
        XCTAssertEqual(controller.testingHighlightedIndex, 0)
        let table = try XCTUnwrap(findDescendant(of: NSTableView.self, in: content))
        XCTAssertTrue(table.rowView(atRow: 0, makeIfNecessary: true) is ThemedTableRowView)

        controller.close()
        controller.show(with: [second], relativeTo: nil)
        XCTAssertEqual(controller.testingQuery, "")
        XCTAssertTrue(controller.testingSelectedURLs.isEmpty)
        XCTAssertEqual(table.numberOfRows, 1)
    }

    func testEnterFromPanelOpensHighlightedURL() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        controller.show(with: [first, second], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(
            controller.testingHandlePanelKeyEvent(
                makeKeyEvent(characters: "\r", keyCode: 36, window: controller.window)
            )
        )
        XCTAssertEqual(openedURLs, [first])
    }

    func testKeypadEnterFromPanelOpensHighlightedURL() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        controller.show(with: [first], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(
            controller.testingHandlePanelKeyEvent(
                makeKeyEvent(characters: "\r", keyCode: 76, window: controller.window)
            )
        )
        XCTAssertEqual(openedURLs, [first])
    }

    func testEnterFromPanelOpensSelectedURLsInFilteredOrder() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/alpha-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/alpha-second.pdf")
        let third = URL(fileURLWithPath: "/tmp/beta.pdf")
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        controller.show(with: [first, second, third], relativeTo: nil)
        defer { controller.close() }
        controller.testingSetQuery("alpha")

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(
            controller.testingHandleResultsKeyEvent(
                makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)
            )
        )
        XCTAssertTrue(
            controller.testingHandleResultsKeyEvent(
                makeKeyEvent(characters: String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, window: controller.window)
            )
        )
        XCTAssertTrue(
            controller.testingHandleResultsKeyEvent(
                makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)
            )
        )

        XCTAssertTrue(
            controller.testingHandlePanelKeyEvent(
                makeKeyEvent(characters: "\r", keyCode: 36, window: controller.window)
            )
        )
        XCTAssertEqual(openedURLs, [first, second])
    }

    func testEnterFromPanelWithEmptyResultsDoesNotOpen() {
        _ = NSApplication.shared
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        controller.show(with: [], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(
            controller.testingHandlePanelKeyEvent(
                makeKeyEvent(characters: "\r", keyCode: 36, window: controller.window)
            )
        )
        XCTAssertEqual(openedURLs, [])
    }

    func testFirstDownArrowFromRecentHistoryOnlyEntersNavigationMode() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        let controller = RecentFilesPaletteController { _ in }
        controller.show(with: [first, second], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(controller.testingInteractionMode, .navigatingResults)
        XCTAssertEqual(controller.testingHighlightedIndex, 0)
        XCTAssertTrue(controller.testingResultsTableIsFirstResponder)
    }

    func testFirstDownArrowAfterSearchOnlyEntersNavigationMode() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/alpha-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/alpha-second.pdf")
        let third = URL(fileURLWithPath: "/tmp/beta.pdf")
        let controller = RecentFilesPaletteController { _ in }
        controller.show(with: [first, second, third], relativeTo: nil)
        defer { controller.close() }
        controller.testingSetQuery("alpha")

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(controller.testingInteractionMode, .navigatingResults)
        XCTAssertEqual(controller.testingHighlightedIndex, 0)
        XCTAssertTrue(controller.testingResultsTableIsFirstResponder)
    }

    func testSecondDownArrowInNavigationMovesToNextRow() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        let third = URL(fileURLWithPath: "/tmp/third.pdf")
        var openedURLs: [URL] = []
        let controller = RecentFilesPaletteController { openedURLs = $0 }
        controller.show(with: [first, second, third], relativeTo: nil)
        defer { controller.close() }

        let downEvent = makeKeyEvent(characters: String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, window: controller.window)

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(controller.testingHandleResultsKeyEvent(downEvent))
        XCTAssertEqual(controller.testingInteractionMode, .navigatingResults)
        XCTAssertEqual(controller.testingHighlightedIndex, 1)
        XCTAssertTrue(openedURLs.isEmpty)
        XCTAssertTrue(controller.window?.isVisible == true)
    }

    func testSpaceKeepsCurrentHighlightAndDoesNotReturnToQuery() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        let third = URL(fileURLWithPath: "/tmp/third.pdf")
        let controller = RecentFilesPaletteController { _ in }
        controller.show(with: [first, second, third], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(
            controller.testingHandleResultsKeyEvent(
                makeKeyEvent(characters: String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, window: controller.window)
            )
        )
        let spaceEvent = makeKeyEvent(characters: " ", keyCode: 49, window: controller.window)

        XCTAssertTrue(controller.testingHandleResultsKeyEvent(spaceEvent))
        XCTAssertEqual(controller.testingHighlightedIndex, 1)
        XCTAssertEqual(controller.testingSelectedURLs, [second])
        XCTAssertTrue(controller.testingResultsTableIsFirstResponder)
        XCTAssertEqual(controller.testingQuery, "")

        XCTAssertTrue(controller.testingHandleResultsKeyEvent(spaceEvent))
        XCTAssertEqual(controller.testingHighlightedIndex, 1)
        XCTAssertEqual(controller.testingSelectedURLs, [])
        XCTAssertTrue(controller.testingResultsTableIsFirstResponder)
        XCTAssertEqual(controller.testingQuery, "")
    }

    func testPrintableKeyFromNavigationReturnsToQueryEditingAndAppendsQuery() {
        _ = NSApplication.shared
        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        let controller = RecentFilesPaletteController { _ in }
        controller.show(with: [first, second], relativeTo: nil)
        defer { controller.close() }

        XCTAssertTrue(controller.testingHandleQueryCommand(#selector(NSResponder.moveDown(_:))))
        let textEvent = makeKeyEvent(characters: "a", keyCode: 0, window: controller.window)

        XCTAssertTrue(controller.testingHandleResultsKeyEvent(textEvent))
        XCTAssertEqual(controller.testingInteractionMode, .editingQuery)
        XCTAssertEqual(controller.testingQuery, "a")
        XCTAssertTrue(controller.testingQueryFieldIsFirstResponder)
    }

}
