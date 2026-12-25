import AppKit
import XCTest
@testable import Serein

@MainActor
final class SettingsShortcutSearchTests: XCTestCase {
    func testSearchInterceptsBindingsAndChordsWithoutChangingThem() throws {
        _ = NSApplication.shared
        var config = AppConfiguration.default
        config.shortcuts.bindings[.highlightSelection] = KeyboardShortcut(key: "x", modifiers: [.command, .option])
        let controller = SettingsWindowController(configuration: config) { _ in XCTFail("Search changed a binding") }
        defer { controller.close() }
        controller.selectPage(.shortcuts)
        let window = try XCTUnwrap(controller.window)
        let root = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(findView(identifier: "shortcutSearchField", in: root) as? NSSearchField)
        let button = try XCTUnwrap(findView(identifier: "shortcutSearchKeyboard", in: root) as? NSButton)
        func rows() -> [String] {
            findAllDescendants(of: SettingsShortcutRow.self, in: root).compactMap { $0.identifier?.rawValue }
        }
        func press(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            XCTAssertTrue(window.performKeyEquivalent(with: makeKeyEvent(characters: key, modifierFlags: modifiers, window: window)))
        }

        press("f")
        XCTAssertNotNil(field.currentEditor())
        XCTAssertTrue(button.sendAction(button.action!, to: button.target))
        press("x", [.command, .option])
        XCTAssertEqual(rows(), ["shortcutRow.highlight_selection"])
        window.firstResponder?.keyDown(with: makeKeyEvent(characters: "a", window: window))
        XCTAssertTrue(rows().isEmpty)
        press("k")
        XCTAssertEqual(rows().count, ShortcutCommand.allCases.filter { $0.builtInShortcutSequence != nil }.count)
        window.appearance = NSAppearance(named: .darkAqua)
        controller.refreshChromeColors()
        XCTAssertEqual(button.state, .on)
        press("o")
        XCTAssertEqual(rows(), ["shortcutRow.open_library_pdf"])
        XCTAssertEqual(field.stringValue, "⌘K → ⌘O")
        window.firstResponder?.keyDown(with: makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: window))
        XCTAssertEqual(button.state, .off)
        XCTAssertEqual(rows().count, ShortcutCommand.allCases.count)
        XCTAssertNotNil(field.currentEditor())
    }
}
