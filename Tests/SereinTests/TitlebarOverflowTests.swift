import AppKit
import XCTest
@testable import Serein

@MainActor
final class TitlebarOverflowTests: XCTestCase {
    func testOverflowReservesSpaceOnlyWhenTabsCannotFitAndFadesScrollableEdges() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let tabs = (0..<5).map { _ in store.newBlankTab() }
        store.setTabPresentationMode(.horizontalTitlebar)
        let strip = TitlebarTabsController(documentStore: store)
        let button = try XCTUnwrap(findView(identifier: "titlebarTabOverflow", in: strip.view))
        let scroll = try XCTUnwrap(findDescendant(of: NSScrollView.self, in: strip.view))
        let width = CGFloat(tabs.count) * DocumentTabItemView.minimumTitlebarWidth
        func layout(_ width: CGFloat) {
            strip.setAvailableSize(width: width, height: TabChrome.titlebarHeight)
            strip.view.layoutSubtreeIfNeeded()
        }
        layout(width)
        XCTAssertTrue(button.isHidden)
        XCTAssertNil(scroll.layer?.mask)
        layout(width - 1)
        XCTAssertFalse(button.isHidden)
        XCTAssertEqual(scroll.frame.maxX, button.frame.minX, accuracy: 0.5)
        XCTAssertEqual(button.frame.width, TabChrome.toolbarButtonSize)
        let mask = try XCTUnwrap(scroll.layer?.mask as? CAGradientLayer)
        let lastColors = try XCTUnwrap(mask.colors as? [CGColor])
        XCTAssertLessThan(try XCTUnwrap(lastColors.first).alpha, try XCTUnwrap(lastColors.last).alpha)
        store.activateTab(sessionID: tabs[0].id, in: store.defaultWindowID)
        strip.view.layoutSubtreeIfNeeded()
        let firstColors = try XCTUnwrap(mask.colors as? [CGColor])
        XCTAssertGreaterThan(try XCTUnwrap(firstColors.first).alpha, try XCTUnwrap(firstColors.last).alpha)
        layout(width)
        XCTAssertTrue(button.isHidden)
        XCTAssertNil(scroll.layer?.mask)
    }

    func testPickerFiltersByDisplayedTitleAndChoosesBySessionID() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let tabs = ["Draft", "Article", "Final draft", "Notes"].map { name in
            let tab = store.newBlankTab()
            store.renameSession(name, for: tab.id)
            return tab
        }
        let picker = TabOverflowPickerController()
        var chosen: UUID?
        var dismissed = false
        picker.onChoose = { id, _ in chosen = id }
        picker.onDismiss = { dismissed = true }
        picker.update(.capture(from: store, windowID: store.defaultWindowID))
        let field = try XCTUnwrap(findDescendant(of: NSSearchField.self, in: picker.view))
        let table = try XCTUnwrap(findDescendant(of: NSTableView.self, in: picker.view))
        let editor = NSTextView()
        func search(_ query: String) {
            field.stringValue = query
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        XCTAssertEqual(table.selectedRow, 3)
        search("unmatched")
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertNil(chosen)
        search("DRAFT")
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        picker.refreshChromeColors()
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(chosen, tabs[2].id)
        XCTAssertTrue(picker.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(dismissed)
    }
}
