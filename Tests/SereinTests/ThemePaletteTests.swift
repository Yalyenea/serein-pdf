import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class ThemePaletteTests: XCTestCase {
    func testReservedKeysAndExistingPinkBinding() throws {
        let parser = AppConfigurationParser()
        let old = try parser.parse("[shortcuts]\nhighlight_color_pink = \"command+shift+p\"\nprint_document = \"command+p\"")
        XCTAssertNil(old.shortcuts.bindings[.highlightColorPink])
        XCTAssertNil(AppConfiguration.default.shortcuts.bindings[.highlightColorPink])
        XCTAssertNil(ShortcutCommand.highlightColorPink.builtInShortcutSequence)
        XCTAssertEqual(old.shortcuts.bindings[.printDocument], KeyboardShortcut(key: "p", modifiers: [.command]))
        XCTAssertThrowsError(try parser.parse("[shortcuts]\nopen_library_pdf = \"command+shift+p\""))
        let custom = try parser.parse("[shortcuts]\nhighlight_color_pink = \"command+control+p\"")
        XCTAssertEqual(custom.shortcuts.bindings[.highlightColorPink], KeyboardShortcut(key: "p", modifiers: [.command, .control]))
    }

    func testPrefixRoutesOnlyTheNextKeyInItsReader() throws {
        _ = NSApplication.shared
        let window = ReaderShortcutWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var commands: [ShortcutCommand] = []
        window.onShortcutSequence = { commands.append($0) }
        func press(_ key: String, _ flags: NSEvent.ModifierFlags = .command) -> Bool {
            window.performKeyEquivalent(with: makeKeyEvent(characters: key, modifierFlags: flags, window: window))
        }
        for flags in [NSEvent.ModifierFlags.command, []] {
            XCTAssertTrue(press("k"))
            XCTAssertTrue(press("t", flags))
            XCTAssertFalse(press("t", []))
        }
        XCTAssertTrue(press("k"))
        XCTAssertTrue(press("o"))
        XCTAssertTrue(press("k"))
        window.sendEvent(makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: window))
        XCTAssertFalse(press("t", []))
        XCTAssertEqual(commands, [.switchCurrentTheme, .switchCurrentTheme, .openLibraryPDF])
    }

    func testPreviewCancelAndSaveFromReader() throws {
        try withTemporaryConfigRoot(self) { root in
            let app = NSApplication.shared
            let originalMode = app.appearance
            let originalTheme = ThemeManager.shared.selection
            let menu = app.mainMenu
            let windowsMenu = app.windowsMenu
            var config = AppConfiguration.default
            config.appearance.mode = .light
            config.appearance.lightTheme = .rosePineDawn
            config.appearance.darkBackground.window = ThemeHexColor(hex: "#192331")
            let file = try AppConfigurationStore(fileURL: root.appendingPathComponent("config.toml"))
            try file.save(config)
            let store = makeIsolatedDocumentStore(appConfiguration: config)
            _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "picker", pageCount: 5))
            let delegate = AppDelegate()
            delegate.documentStore = store
            let reader = delegate.makeWindowController(windowID: store.defaultWindowID)
            delegate.installMenuForTesting(documentStore: store, controllers: [reader], configStore: file)
            defer {
                delegate.themePaletteController?.dismiss()
                NotificationCenter.default.removeObserver(delegate)
                reader.close()
                app.mainMenu = menu
                app.windowsMenu = windowsMenu
                app.appearance = originalMode
                ThemeManager.shared.apply(light: originalTheme.light, dark: originalTheme.dark,
                    lightBackground: originalTheme.lightBackground, darkBackground: originalTheme.darkBackground)
            }
            delegate.applyApplicationAppearance()
            let window = try XCTUnwrap(reader.window)
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            window.layoutIfNeeded()
            let pdf = split.readerViewController.pdfView
            let page = try XCTUnwrap(pdf.currentPage)
            let scale = pdf.scaleFactor
            let paletteItem = try XCTUnwrap(app.mainMenu?.items.first?.submenu?.items.first {
                $0.action == #selector(AppDelegate.showCommandPalette(_:))
            })
            XCTAssertEqual(paletteItem.keyEquivalent, "p")
            XCTAssertEqual(paletteItem.keyEquivalentModifierMask, [.command, .shift])
            @MainActor func open() throws -> CompactPalettePanel {
                XCTAssertTrue(window.performKeyEquivalent(with: makeKeyEvent(characters: "k", modifierFlags: .command, window: window)))
                XCTAssertNil(delegate.commandPaletteController)
                window.sendEvent(makeKeyEvent(characters: "t", keyCode: 17, window: window))
                return try XCTUnwrap(delegate.themePaletteController?.window as? CompactPalettePanel)
            }
            @MainActor func search(_ text: String, in panel: NSWindow) throws -> NSTableView {
                let content = try XCTUnwrap(panel.contentView)
                let field = try XCTUnwrap(findDescendant(of: NSSearchField.self, in: content))
                field.stringValue = text
                delegate.themePaletteController?.controlTextDidChange(.init(name: NSControl.textDidChangeNotification, object: field))
                return try XCTUnwrap(findDescendant(of: NSTableView.self, in: content))
            }
            @MainActor func key(_ code: UInt16, in panel: NSWindow) {
                panel.sendEvent(makeKeyEvent(characters: "", keyCode: code, window: panel))
            }
            let panel = try open()
            let table = try search("", in: panel)
            XCTAssertEqual(table.numberOfRows, 47)
            XCTAssertEqual(table.selectedRow, 2)
            key(125, in: panel)
            XCTAssertEqual(ThemeManager.shared.selection.light, .absolutely)
            XCTAssertEqual(table.selectedRow, 3)
            key(125, in: panel)
            XCTAssertEqual(table.selectedRow, 4)
            XCTAssertEqual(ThemeManager.shared.selection.light, .catppuccin)
            key(126, in: panel)
            XCTAssertEqual(table.selectedRow, 3)
            let filtered = try search("tkyng", in: panel)
            XCTAssertEqual(filtered.numberOfRows, 2)
            XCTAssertEqual(ThemeManager.shared.selection.light, .absolutely)
            key(125, in: panel)
            XCTAssertEqual(ThemeManager.shared.selection.dark, .tokyoNight)
            XCTAssertEqual(app.appearance?.name, .darkAqua)
            XCTAssertEqual(try file.load(), config)
            XCTAssertEqual(store.appConfiguration, config)
            XCTAssertTrue(pdf.currentPage === page)
            XCTAssertEqual(pdf.scaleFactor, scale, accuracy: 0.001)
            key(53, in: panel)
            XCTAssertNil(delegate.themePaletteController)
            XCTAssertEqual(ThemeManager.shared.selection.light, .rosePineDawn)
            XCTAssertEqual(app.appearance?.name, .aqua)
            let second = try open()
            _ = try search("nord", in: second)
            key(36, in: second)
            XCTAssertNil(delegate.themePaletteController)
            let saved = try file.load()
            XCTAssertEqual(saved.appearance.darkTheme, .nord)
            XCTAssertEqual(saved.appearance.mode, .dark)
            XCTAssertEqual(saved.appearance.lightTheme, .rosePineDawn)
            XCTAssertEqual(saved.appearance.darkBackground, config.appearance.darkBackground)
            XCTAssertEqual(store.appConfiguration, saved)
            delegate.toggleNightMode(nil)
            let third = try open()
            key(125, in: third)
            delegate.themePaletteController?.windowDidResignKey(.init(name: NSWindow.didResignKeyNotification, object: third))
            XCTAssertNil(delegate.themePaletteController)
            XCTAssertEqual(delegate.temporaryAppearanceMode, .light)
            XCTAssertEqual(ThemeManager.shared.selection.light, .rosePineDawn)
            XCTAssertEqual(try file.load(), saved)
            var automatic = saved
            automatic.appearance.mode = .system
            XCTAssertTrue(delegate.applyUpdatedConfiguration(automatic))
            let wasDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let fourth = try open()
            _ = try search(wasDark ? "dawn" : "dracula", in: fourth)
            key(125, in: fourth)
            key(36, in: fourth)
            let chosen = try file.load().appearance
            XCTAssertEqual(chosen.mode, .system)
            XCTAssertEqual(delegate.temporaryAppearanceMode, wasDark ? .light : .dark)
            if wasDark { XCTAssertEqual(chosen.lightTheme, .rosePineDawn) }
            else { XCTAssertEqual(chosen.darkTheme, .dracula) }
            delegate.toggleNightMode(nil)
            XCTAssertNil(delegate.temporaryAppearanceMode)
            XCTAssertNil(app.appearance)
        }
    }
}
