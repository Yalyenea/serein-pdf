import AppKit
import XCTest
@testable import Serein

@MainActor
final class CommandLayoutTests: XCTestCase {
    func testRoundTripPreservesHiddenPositionsAndRejectsInvalidActions() throws {
        let parser = AppConfigurationParser()
        var config = AppConfiguration.default
        for surface in CommandSurface.allCases {
            var items = Array(config.commandLayout.items(for: surface).reversed())
            XCTAssertEqual(items.count, Set(surface.commands).count)
            items[1].isVisible = false
            config.commandLayout.setItems(items, for: surface)
        }
        config.shortcuts.bindings[.copyArea] = KeyboardShortcut(key: "x", modifiers: [.command, .option])
        let reloaded = try parser.parse(AppConfigurationFile.render(config))
        XCTAssertEqual(reloaded, config)
        XCTAssertFalse(reloaded.commandLayout.items(for: .selectionMenu)[1].isVisible)
        XCTAssertThrowsError(try parser.parse("[command_layout]\nlink_menu = [\"open_link\", \"-open_link\"]"))
        XCTAssertThrowsError(try parser.parse("[command_layout]\nlink_menu = [\"delete_pages\"]"))
        XCTAssertTrue(ShortcutCommand.drawPDFInk.matchesShortcutSearch("PDF Tools", binding: nil))
        XCTAssertTrue(ShortcutCommand.toolbarTop.matchesShortcutSearch("PDF Toolbar", binding: nil))
        XCTAssertTrue(ShortcutCommand.copyImage.matchesShortcutSearch("右键菜单", binding: nil))
    }

    func testToolsSettingsEditOnlyOneListAndShareBindingsWithShortcuts() throws {
        _ = NSApplication.shared
        var saved = AppConfiguration.default
        let settings = SettingsWindowController(configuration: saved) { saved = $0 }
        defer { settings.close() }
        settings.selectPage(.tools)
        let window = try XCTUnwrap(settings.window)
        window.setContentSize(window.contentMinSize)
        window.layoutIfNeeded()
        let root = try XCTUnwrap(window.contentView)
        let tools = try XCTUnwrap(findView(identifier: "toolsPage", in: root) as? SettingsToolsView)
        let table = try XCTUnwrap(findView(identifier: "toolList", in: root) as? NSTableView)
        for surface in CommandSurface.allCases {
            tools.select(surface)
            window.layoutIfNeeded()
            XCTAssertEqual(table.numberOfRows, surface.commands.count)
            XCTAssertLessThanOrEqual(table.bounds.width, try XCTUnwrap(table.enclosingScrollView).contentSize.width + 1)
        }
        tools.select(.selectionMenu)
        window.layoutIfNeeded()
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let toggle = try XCTUnwrap(findView(identifier: "toolVisible.copy_selection", in: cell) as? SettingsSwitch)
        XCTAssertTrue(toggle.activate())
        XCTAssertEqual(saved.commandLayout[.selectionMenu], Array(CommandSurface.selectionMenu.commands.dropFirst()))
        settings.sync(configuration: saved)
        tools.move(from: 2, to: 0)
        XCTAssertEqual(saved.commandLayout[.selectionMenu].first, .translateSelection)
        XCTAssertEqual(saved.commandLayout[.pageMenu], CommandSurface.pageMenu.commands)
        settings.sync(configuration: saved)
        let translated = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let capture = try XCTUnwrap(findView(identifier: "toolShortcut.translate_selection", in: translated) as? SettingsShortcutCaptureButton)
        let shortcut = KeyboardShortcut(key: "x", modifiers: [.option])
        capture.onShortcutCaptured?(shortcut)
        XCTAssertEqual(saved.shortcuts.bindings[.translateSelection], shortcut)
        settings.sync(configuration: saved)
        let restore = try XCTUnwrap(findView(identifier: "restoreToolList", in: tools) as? NSButton)
        XCTAssertTrue(restore.sendAction(restore.action, to: restore.target))
        XCTAssertEqual(saved.commandLayout, CommandLayout())
        XCTAssertEqual(saved.shortcuts.bindings[.translateSelection], shortcut)
        settings.sync(configuration: saved)
        settings.selectPage(.shortcuts)
        let standard = try XCTUnwrap(findView(identifier: "shortcutCapture.translate_selection", in: root) as? SettingsShortcutCaptureButton)
        XCTAssertEqual(standard.shortcut, shortcut)
    }

    func testTopLevelToolsAndContextRoutingAreIndependentOfVisibility() throws {
        let app = NSApplication.shared
        let oldMenu = app.mainMenu, oldWindows = app.windowsMenu
        var config = AppConfiguration.default
        config.commandLayout[.pageMenu] = []
        config.commandLayout[.toolbarMenu] = [.toolbarBottom, .toolbarAlways]
        config.shortcuts.bindings[.copyArea] = KeyboardShortcut(key: "x", modifiers: [.command, .option])
        let store = makeIsolatedDocumentStore(appConfiguration: config)
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "tool-commands"))
        let controller = MainWindowController(documentStore: store)
        let delegate = AppDelegate()
        defer {
            NotificationCenter.default.removeObserver(delegate)
            controller.close()
            app.mainMenu = oldMenu
            app.windowsMenu = oldWindows
        }
        delegate.installMenuForTesting(documentStore: store, controllers: [controller])
        let tools = try XCTUnwrap(app.mainMenu?.item(withTitle: ShortcutSection.pdfTools.title)?.submenu)
        let commands = tools.items.compactMap { $0.representedObject as? ShortcutCommand }
        XCTAssertTrue(Set(PDFMarkupTool.allCases.map(\.command)).isSubset(of: commands))
        XCTAssertTrue(Set(CommandSurface.toolbarMenu.commands).isSubset(of: commands))
        let handlers = delegate.shortcutHandlerMap()
        for surface in CommandSurface.allCases {
            for command in surface.commands { XCTAssertNotNil(handlers[command], command.rawValue) }
        }
        var options = config.layout.pdfToolbar
        let menu = PDFToolbarMenu(configuration: config) { options = $0 }
        XCTAssertEqual(menu.items.compactMap(\.boundCommand), [.toolbarBottom, .toolbarAlways])
        menu.performActionForItem(at: menu.numberOfItems - 1)
        XCTAssertEqual(options.visibility, .always)
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        let palette = delegate.availableCommandPaletteCommands(targetWindowID: controller.windowID).map(\.command)
        XCTAssertTrue(palette.contains(.toolbarLeft))
        XCTAssertTrue(palette.contains(.copyArea))
        XCTAssertFalse(palette.contains(.deletePages))
        let shortcuts = ReaderShortcutsController(shortcutsProvider: { config.shortcuts.bindings }, handlerProvider: { handlers })
        let event = makeKeyEvent(characters: "x", modifierFlags: [.command, .option], window: window)
        delegate.withCommandWindowContext(controller.windowID) {
            XCTAssertTrue(shortcuts.handleShortcutEvent(for: event, in: window))
        }
        XCTAssertTrue(controller.splitViewController.readerViewController.pdfContainerView.areaSelectionOverlay.isSelecting)
    }
}
