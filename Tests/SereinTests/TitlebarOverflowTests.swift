import AppKit
import XCTest
@testable import Serein

@MainActor
final class TitlebarOverflowTests: XCTestCase {
    func testMergeTitleAndIconRecolorInTheOpenPicker() throws {
        _ = NSApplication.shared
        let previous = ThemeManager.shared.selection
        defer {
            ThemeManager.shared.apply(light: previous.light, dark: previous.dark,
                                      lightBackground: previous.lightBackground, darkBackground: previous.darkBackground)
        }
        let store = makeIsolatedDocumentStore()
        let picker = TabOverflowPickerController()
        let background = ThemeHexColor(hex: "#F1ECD4")
        ThemeManager.shared.apply(light: .normal, dark: .rosePineMoon,
                                  darkBackground: .init(page: background, window: background))
        picker.update(TabsFingerprint.capture(from: store, windowID: store.defaultWindowID), mergeCount: 2)
        let window = CompactPalettePanel(size: picker.preferredContentSize, title: "Tabs", surface: picker.panel)
        defer { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        window.alphaValue = 0
        window.orderBack(nil)
        picker.refreshChromeColors()
        let button = try XCTUnwrap(findView(identifier: "overflowMergePDFs", in: picker.view) as? NSButton)
        let old = try XCTUnwrap(button.contentTintColor)
        ThemeManager.shared.apply(light: .normal, dark: .rosePineMoon)
        picker.refreshChromeColors()
        let now = try XCTUnwrap(button.contentTintColor)
        let title = try XCTUnwrap(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            XCTAssertNotEqual(ThemeHexColor(color: old), ThemeHexColor(color: now))
            XCTAssertEqual(ThemeHexColor(color: now), ThemeHexColor(color: NightModeStyle.primaryTextColor))
            XCTAssertEqual(ThemeHexColor(color: now), ThemeHexColor(color: title))
        }
    }

    func testOverflowIsAttachedToTheReaderAndCanReopenAfterMenuClose() throws {
        _ = NSApplication.shared
        var config = AppConfiguration.default
        config.layout.glassEnabled = true
        let store = makeIsolatedDocumentStore(appConfiguration: config)
        for _ in 0..<14 { _ = store.newBlankTab() }
        store.setTabPresentationMode(.horizontalTitlebar)
        let main = MainWindowController(documentStore: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        window.setContentSize(.init(width: 755, height: 560))
        window.alphaValue = 0
        window.orderBack(nil)
        window.layoutIfNeeded()
        let root = try XCTUnwrap(window.contentView?.superview)
        let button = try XCTUnwrap(findView(identifier: "titlebarTabOverflow", in: root) as? NSButton)
        XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        for attempt in 1...2 {
            // Dispatch synchronously, without the button animation's nested event loop.
            XCTAssertTrue(button.sendAction(try XCTUnwrap(button.action), to: button.target))
            let panel = try XCTUnwrap(window.childWindows?.compactMap { $0 as? CompactPalettePanel }.first,
                                      "Expected attached picker on open \(attempt)")
            XCTAssertEqual(panel.usesGlass, config.layout.usesGlass)
            XCTAssertTrue((panel.firstResponder as? NSTextView)?.isFieldEditor == true)
            panel.performClose(nil)
            XCTAssertFalse(window.childWindows?.contains(panel) == true)
        }
    }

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
