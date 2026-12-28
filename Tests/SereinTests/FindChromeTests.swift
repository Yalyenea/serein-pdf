import AppKit
import XCTest
@testable import Serein

@MainActor
final class FindChromeTests: XCTestCase {
    func testNoticesClearWindowControlsAndDoNotInterceptPageClicks() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "notice-position"))
        store.setTabPresentationMode(.verticalSidebar)
        store.setLeftSidebarVisible(false)
        store.setRightSidebarVisible(false)
        let main = MainWindowController(documentStore: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let reader = try XCTUnwrap((window.contentViewController as? SplitViewController)?.readerViewController)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let mode = try XCTUnwrap(findView(identifier: "annotationModeNotice", in: reader.view))
        let title = try XCTUnwrap(findView(identifier: "documentTitleNotice", in: reader.view))
        for type in AnnotationMarkupType.allCases {
            reader.triggerAnnotationShortcut(type)
            reader.showSwitchTitleToast(String(repeating: "PDF", count: 50))
            window.layoutIfNeeded()
            XCTAssertFalse(mode.isHidden)
            let modeLabel = try XCTUnwrap((mode as? ReaderNoticeView)?.label)
            XCTAssertEqual(modeLabel.stringValue, type.modeTitle)
            let alignment = modeLabel.alignmentRect(forFrame: modeLabel.frame)
            XCTAssertGreaterThanOrEqual(alignment.width, modeLabel.intrinsicContentSize.width)
            XCTAssertGreaterThan(try XCTUnwrap((title as? ReaderNoticeView)?.label.bounds.width), 100)
            XCTAssertLessThan(mode.convert(mode.bounds, to: nil).maxY, close.convert(close.bounds, to: nil).minY)
            XCTAssertFalse(mode.frame.intersects(title.frame))
            for notice in [mode, title] {
                XCTAssertNil(notice.hitTest(NSPoint(x: notice.frame.midX, y: notice.frame.midY)))
            }
        }
    }

    func testInvertedWindowColorRetintsGlassAndSelectionWithoutReplacingEditor() throws {
        guard #available(macOS 26, *) else { return }
        _ = NSApplication.shared
        let manager = ThemeManager.shared
        let saved = manager.selection
        defer {
            manager.apply(light: saved.light, dark: saved.dark,
                          lightBackground: saved.lightBackground, darkBackground: saved.darkBackground)
        }
        let bar = FindBarView()
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 700, height: 44),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = bar
        window.appearance = .init(named: .darkAqua)
        bar.setQuery("attention")
        bar.focusQueryField()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        let selection = editor.selectedRange()
        for light in [true, false, true] {
            manager.apply(light: .normal, dark: .rosePineMoon,
                          darkBackground: .init(window: ThemeHexColor(hex: light ? "#F1ECD4" : "#132232")))
            bar.refreshChromeColors(usesGlass: true)
            let glass = try XCTUnwrap(findDescendant(of: NSGlassEffectView.self, in: bar))
            let appearance: NSAppearance.Name = light ? .aqua : .darkAqua
            XCTAssertEqual(glass.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), appearance)
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertEqual(editor.selectedRange(), selection)
            XCTAssertEqual(editor.string, "attention")
            XCTAssertEqual(try XCTUnwrap(ThemeHexColor(color: editor.insertionPointColor)).components.luminance < 0.18, light)
        }
    }

    func testNarrowFindKeepsEditableQueryAndPreservesFiltersWhenWidened() throws {
        _ = NSApplication.shared
        let bar = FindBarView()
        let query = try XCTUnwrap(findView(identifier: "findQuery", in: bar) as? NSTextField)
        let filters = try XCTUnwrap(findView(identifier: "findFilters", in: bar))
        let options = SearchOptions(isCaseSensitive: true, matchesWholeWords: true)
        let menu = bar.filterMenu()
        for index in [1, 3, 4] {
            let item = try XCTUnwrap(menu.item(at: index))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        bar.setQuery("attention")
        bar.setStatus(matchIndex: 120, totalMatches: 10480)
        for width: CGFloat in [320, 440, 760, 320] {
            bar.frame.size = NSSize(width: width, height: bar.intrinsicContentSize.height)
            bar.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(query.frame.width, 120)
            XCTAssertEqual(filters.isHidden, width == 760)
            XCTAssertEqual(query.stringValue, "attention")
            XCTAssertEqual(bar.scope, .allOpen)
            XCTAssertEqual(bar.searchOptions, options)
        }
    }

    func testCollapsedSidebarsLeaveFindCloseButtonClickable() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeBlankPDF(named: "find-close")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        _ = try store.open(documentAt: url)
        store.setTabPresentationMode(.verticalSidebar)
        store.setLeftSidebarVisible(false)
        store.setRightSidebarVisible(false)
        let main = MainWindowController(documentStore: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let root = try XCTUnwrap(window.contentView?.superview)
        main.showFindBar()
        window.layoutIfNeeded()
        let close = try XCTUnwrap(findView(identifier: "findClose", in: root))
        let center = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: root)
        XCTAssertTrue(root.hitTest(center) === close)
    }

    func testRepeatedHitEmphasizesItsOwnOccurrence() throws {
        let url = try TestPDFFixtures.makeSearchablePDF(named: "repeat", pages: ["needle and needle"])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: url)
        store.updateSearch(query: "needle", scope: .currentDocument, in: store.defaultWindowID)
        waitForDocumentSearch(in: store)
        let results = SearchResultsViewController(documentStore: store, windowID: store.defaultWindowID)
        let table = try XCTUnwrap(findDescendant(of: NSTableView.self, in: results.view))
        let second = try XCTUnwrap(results.tableView(table, viewFor: table.tableColumns[0], row: 2) as? NSTableCellView)
        second.frame.size = NSSize(width: 300, height: 42)
        second.layoutSubtreeIfNeeded()
        let content = try XCTUnwrap(second.textField?.attributedStringValue)
        XCTAssertEqual(content.string, "needle and needle")
        guard content.length == 17 else { return }
        XCTAssertNil(content.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertNotNil(content.attribute(.backgroundColor, at: 11, effectiveRange: nil))
    }
}
