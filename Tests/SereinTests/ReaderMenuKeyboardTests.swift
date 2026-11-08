import AppKit
import XCTest
@testable import Serein

@MainActor
final class ReaderMenuKeyboardTests: XCTestCase {
    func testLockShortcutsSwitchScopeAndUnlockWithoutOverlappingStates() throws {
        try withTemporaryConfigRoot(self) { root in
            let app = NSApplication.shared
            let previousMenu = app.mainMenu
            let previousWindowsMenu = app.windowsMenu
            let previousAppearance = app.appearance
            let previousTheme = ThemeManager.shared.selection
            var configuration = AppConfiguration.default
            configuration.reader.autoLockAfterFitTextWidth = true
            let configStore = try AppConfigurationStore(fileURL: root.appendingPathComponent("config.toml"))
            try configStore.save(configuration)
            let store = makeIsolatedDocumentStore(appConfiguration: configuration)
            let controller = MainWindowController(documentStore: store)
            let delegate = AppDelegate()
            let window = try XCTUnwrap(controller.window)
            defer {
                NotificationCenter.default.removeObserver(delegate)
                controller.close()
                app.mainMenu = previousMenu
                app.windowsMenu = previousWindowsMenu
                app.appearance = previousAppearance
                ThemeManager.shared.apply(light: previousTheme.light, dark: previousTheme.dark,
                    lightBackground: previousTheme.lightBackground, darkBackground: previousTheme.darkBackground)
            }
            let other = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "other-lock-scope"))
            let session = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
                named: "active-lock-scope", pages: ["Selectable text for automatic width fitting."]))
            controller.showWindow(nil)
            window.makeKeyAndOrderFront(nil)
            settle(window)
            delegate.installMenuForTesting(documentStore: store, controllers: [controller], configStore: configStore)
            controller.fitReaderToTextWidth()
            settle(window)
            XCTAssertEqual(store.session(for: session.id)?.isHorizontalPanLocked, true)
            let menu = try XCTUnwrap(app.mainMenu)
            let localItem = try XCTUnwrap(find(.toggleHorizontalPanLock, in: menu))
            let globalItem = try XCTUnwrap(find(.toggleGlobalHorizontalPanLock, in: menu))
            let icon = try XCTUnwrap(findView(identifier: "panLockIndicator", in: XCTUnwrap(window.contentView)) as? NSImageView)
            let localImage = try XCTUnwrap(icon.image?.tiffRepresentation)
            var globalImage: Data?

            for (shift, global, local) in [
                (true, true, false), (false, false, true), (false, false, false),
                (true, true, false), (true, false, false), (false, false, true),
                (true, true, false), (true, false, false),
            ] {
                XCTAssertTrue(delegate.validateMenuItem(localItem))
                XCTAssertTrue(menu.performKeyEquivalent(with: makeKeyEvent(
                    characters: shift ? "L" : "l", keyCode: 37,
                    charactersIgnoringModifiers: shift ? "L" : "l",
                    modifierFlags: shift ? [.shift] : [], window: window)))
                settle(window)
                XCTAssertEqual(store.appConfiguration.reader.globalHorizontalPanLock, global)
                XCTAssertEqual(try configStore.load().reader.globalHorizontalPanLock, global)
                XCTAssertEqual(store.session(for: session.id)?.isHorizontalPanLocked, local)
                XCTAssertEqual(controller.isHorizontalPanLocked, global || local)
                XCTAssertEqual(store.effectiveHorizontalPanLock(for: try XCTUnwrap(store.session(for: other.id))), global)
                XCTAssertTrue(delegate.validateMenuItem(localItem))
                XCTAssertTrue(delegate.validateMenuItem(globalItem))
                XCTAssertEqual(localItem.state, local ? .on : .off)
                XCTAssertEqual(globalItem.state, global ? .on : .off)
                XCTAssertEqual(icon.isHidden, !global && !local)
                XCTAssertNil(icon.toolTip)
                if global { globalImage = try XCTUnwrap(icon.image?.tiffRepresentation) }
            }
            XCTAssertNotEqual(localImage, try XCTUnwrap(globalImage))
        }
    }

    func testPrintMenuTracksCurrentPDFAndBlankTab() throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        let previousWindowsMenu = app.windowsMenu
        let store = makeIsolatedDocumentStore()
        let reader = MainWindowController(documentStore: store)
        let delegate = AppDelegate()
        let window = try XCTUnwrap(reader.window)
        delegate.installMenuForTesting(documentStore: store, controllers: [reader])
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        defer {
            NotificationCenter.default.removeObserver(delegate)
            reader.close()
            app.mainMenu = previousMenu
            app.windowsMenu = previousWindowsMenu
        }
        let item = try XCTUnwrap(find(.printDocument, in: XCTUnwrap(app.mainMenu)))
        XCTAssertFalse(delegate.validateMenuItem(item))

        let url = try TestPDFFixtures.makeLabeledPDF(named: "print-menu", pageSizes: [NSSize(width: 612, height: 792)])
        let session = try store.open(documentAt: url, in: reader.windowID)
        _ = try store.pdfDocument(for: session.id)
        let mainMenu = try XCTUnwrap(app.mainMenu)
        XCTAssertEqual(Array(mainMenu.items.prefix(3).map(\.title)),
                       ["Serein", L10n.text("File", "文件"), L10n.text("Recent", "最近")])
        XCTAssertFalse(mainMenu.items.contains { $0.title == L10n.text("Edit", "编辑") })
        let recentMenu = try XCTUnwrap(mainMenu.items[2].submenu)
        let recentItem = try XCTUnwrap(recentMenu.items.first { ($0.representedObject as? URL) == url })
        XCTAssertTrue(recentItem.target === delegate)
        XCTAssertNotNil(recentItem.action)
        XCTAssertTrue(delegate.validateMenuItem(item))
        XCTAssertEqual(item.keyEquivalent, "p")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command])
        store.setDirty(true, for: session.id)
        XCTAssertTrue(delegate.validateMenuItem(item))
        store.setDirty(false, for: session.id)

        _ = store.newBlankTab(in: reader.windowID)
        XCTAssertFalse(delegate.validateMenuItem(item))
    }

    func testAuxiliaryEditorsKeepControlBindingsWithSplitReaderOpen() throws {
        guard ProcessInfo.processInfo.environment["SEREIN_KEYBOARD_TEST_CHILD"] == "1" else {
            try runInIsolatedApplication()
            return
        }
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        TestActivation.forceFrontmost()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        var failure: Error?
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            do { try self.exerciseAuxiliaryEditors() }
            catch { failure = error }
            NSApp.stop(nil)
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        // SwiftPM has no application event loop; key-window transitions require one.
        NSApp.run()
        if let failure { throw failure }
    }

    func testWorkspaceMenuShortcutsSwitchEmptyWorkspacesInBothTabModes() throws {
        guard ProcessInfo.processInfo.environment["SEREIN_KEYBOARD_TEST_CHILD"] == "1" else {
            try runInIsolatedApplication(testName: "testWorkspaceMenuShortcutsSwitchEmptyWorkspacesInBothTabModes")
            return
        }
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        TestActivation.forceFrontmost()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        var failure: Error?
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            do { try self.exerciseWorkspaceKeyboardNavigation() }
            catch { failure = error }
            NSApp.stop(nil)
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        if let failure { throw failure }
    }

    private func runInIsolatedApplication(testName: String = "testAuxiliaryEditorsKeepControlBindingsWithSplitReaderOpen") throws {
        // NSApplication's launch and activation lifecycle cannot be reset between tests.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xctest", "-XCTest",
            "SereinTests.ReaderMenuKeyboardTests/\(testName)",
            Bundle(for: Self.self).bundleURL.path]
        let environmentKeys: Set<String> = ["PATH", "HOME", "TMPDIR", "USER", "LOGNAME", "DEVELOPER_DIR", "SDKROOT"]
        process.environment = ProcessInfo.processInfo.environment.filter { environmentKeys.contains($0.key) }
        process.environment?["SEREIN_KEYBOARD_TEST_CHILD"] = "1"
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, result)
        XCTAssertTrue(result.contains("Executed 1 test"), result)
    }

    private func exerciseWorkspaceKeyboardNavigation() throws {
        let previousMenu = NSApp.mainMenu
        let previousWindowsMenu = NSApp.windowsMenu
        let store = makeIsolatedDocumentStore()
        let controller = MainWindowController(documentStore: store)
        let window = try XCTUnwrap(controller.window)
        let delegate = AppDelegate()
        defer {
            NotificationCenter.default.removeObserver(delegate)
            controller.close()
            NSApp.mainMenu = previousMenu
            NSApp.windowsMenu = previousWindowsMenu
        }
        window.setContentSize(NSSize(width: 1300, height: 800))
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        TestActivation.forceFrontmost()
        settle(window)
        delegate.installMenuForTesting(documentStore: store, controllers: [controller])
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let previousItem = try XCTUnwrap(find(.previousWorkspace, in: menu))
        let nextItem = try XCTUnwrap(find(.nextWorkspace, in: menu))
        let ninthItem = try XCTUnwrap(find(.workspace9, in: menu))
        XCTAssertFalse(delegate.validateMenuItem(previousItem))
        XCTAssertFalse(delegate.validateMenuItem(nextItem))
        XCTAssertFalse(delegate.validateMenuItem(ninthItem))

        let url = try TestPDFFixtures.makeLabeledPDF(named: "workspace-menu-keys",
            pageSizes: Array(repeating: NSSize(width: 612, height: 792), count: 8))
        _ = try store.open(documentAt: url, in: controller.windowID)
        // Keep enough reader width for two panes on smaller CI displays.
        store.setLeftSidebarVisible(false, in: controller.windowID)
        store.setRightSidebarVisible(false, in: controller.windowID)
        settle(window)
        XCTAssertTrue(controller.splitCurrentPDF(layout: .sideBySide))
        settle(window)
        let originalID = try XCTUnwrap(store.activeWorkspaceID(in: controller.windowID))
        let cloneID = try XCTUnwrap(store.activeSessionID(in: controller.windowID))
        let clonePane = store.focusedPane(in: controller.windowID)
        let layout = try XCTUnwrap(store.readerLayout(in: controller.windowID))
        var workspaceIDs = [originalID]
        for number in 2...9 {
            workspaceIDs.append(try XCTUnwrap(store.createWorkspace(name: "Space \(number)", in: controller.windowID)))
        }

        for presentation in [TabPresentationMode.verticalSidebar, .horizontalTitlebar] {
            store.setTabPresentationMode(presentation, in: controller.windowID)
            store.activateWorkspace(originalID, in: controller.windowID)
            settle(window)
            XCTAssertTrue(delegate.validateMenuItem(previousItem))
            XCTAssertTrue(delegate.validateMenuItem(nextItem))
            XCTAssertTrue(delegate.validateMenuItem(ninthItem))
            XCTAssertEqual(ninthItem.title, "9. Space 9")
            XCTAssertEqual(nextItem.keyEquivalent, "\u{F703}")
            XCTAssertEqual(nextItem.keyEquivalentModifierMask, [.command, .option])
            XCTAssertEqual(ninthItem.keyEquivalent, "9")
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            let reader = try XCTUnwrap(split.readerWorkspaceViewController.readerViewController(for: clonePane))
            let pendingPosition = ReadingPosition(pageIndex: 5, point: NSPoint(x: 29, y: 105))
            reader.testingScheduleReadingPositionWriteback(pendingPosition, for: cloneID)
            XCTAssertTrue(reader.testingHasPendingReadingPositionWriteback)

            NSApp.sendEvent(makeKeyEvent(characters: "\u{F703}", keyCode: 124,
                                        modifierFlags: [.command, .option], window: window))
            XCTAssertEqual(store.activeWorkspaceID(in: controller.windowID), workspaceIDs[1])
            XCTAssertTrue(store.sessions(in: controller.windowID).isEmpty)
            XCTAssertEqual(store.session(for: cloneID)?.lastReadPosition, pendingPosition)
            NSApp.sendEvent(makeKeyEvent(characters: "9", keyCode: 25,
                                        modifierFlags: [.command, .option], window: window))
            XCTAssertEqual(store.activeWorkspaceID(in: controller.windowID), workspaceIDs[8])
            XCTAssertTrue(delegate.validateMenuItem(ninthItem))
            XCTAssertEqual(ninthItem.state, .on)
            NSApp.sendEvent(makeKeyEvent(characters: "\u{F703}", keyCode: 124,
                                        modifierFlags: [.command, .option], window: window))
            XCTAssertEqual(store.activeWorkspaceID(in: controller.windowID), originalID)
            XCTAssertEqual(store.readerLayout(in: controller.windowID), layout)
            XCTAssertEqual(store.focusedPane(in: controller.windowID), clonePane)
            NSApp.sendEvent(makeKeyEvent(characters: "\u{F702}", keyCode: 123,
                                        modifierFlags: [.command, .option], window: window))
            XCTAssertEqual(store.activeWorkspaceID(in: controller.windowID), workspaceIDs[8])
            NSApp.sendEvent(makeKeyEvent(characters: "1", keyCode: 18,
                                        modifierFlags: [.command, .option], window: window))
            XCTAssertEqual(store.activeWorkspaceID(in: controller.windowID), originalID)
        }
    }

    private func exerciseAuxiliaryEditors() throws {
        let previousMenu = NSApp.mainMenu
        let store = makeIsolatedDocumentStore()
        let reader = MainWindowController(documentStore: store)
        let readerWindow = try XCTUnwrap(reader.window)
        let delegate = AppDelegate()
        let palette = RecentFilesPaletteController { _ in }
        let settings = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
                                styleMask: [.titled], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        defer {
            if sheet.sheetParent != nil { readerWindow.endSheet(sheet) }
            sheet.orderOut(nil)
            settings.orderOut(nil)
            palette.close()
            reader.close()
            NSApp.mainMenu = previousMenu
        }
        let url = try TestPDFFixtures.makeLabeledPDF(named: "menu-editor", pageSizes: [NSSize(width: 612, height: 792)])
        _ = try store.open(documentAt: url)
        store.setLeftSidebarVisible(false)
        store.setRightSidebarVisible(false)
        readerWindow.setContentSize(NSSize(width: 1400, height: 900))
        reader.showWindow(nil)
        readerWindow.makeKeyAndOrderFront(nil)
        TestActivation.forceFrontmost()
        settle(readerWindow)
        XCTAssertTrue(reader.splitCurrentPDF(layout: .sideBySide))
        settle(readerWindow)
        delegate.installMenuForTesting(documentStore: store, controllers: [reader])
        let focus = store.focusedPane(in: reader.windowID)
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let focusItems = try [ShortcutCommand.focusPaneLeft, .focusPaneDown, .focusPaneUp, .focusPaneRight].map {
            try XCTUnwrap(find($0, in: menu))
        }
        XCTAssertTrue(focusItems.allSatisfy(\.isEnabled))

        palette.show(with: [url], relativeTo: readerWindow)
        let paletteWindow = try XCTUnwrap(palette.window)
        let queryEditor = try XCTUnwrap(paletteWindow.firstResponder as? NSTextView)
        try assertNativeControlEditing(queryEditor, in: paletteWindow, focusItems: focusItems)
        XCTAssertEqual(store.focusedPane(in: reader.windowID), focus)
        palette.close()

        let settingsEditor = NSTextView(frame: settings.contentView!.bounds)
        settings.contentView = settingsEditor
        settings.makeKeyAndOrderFront(nil)
        XCTAssertTrue(settings.makeFirstResponder(settingsEditor))
        try assertNativeControlEditing(settingsEditor, in: settings, focusItems: focusItems)
        XCTAssertEqual(store.focusedPane(in: reader.windowID), focus)
        settings.orderOut(nil)

        readerWindow.makeKeyAndOrderFront(nil)
        XCTAssertTrue(focusItems.allSatisfy(\.isEnabled))
        let sheetEditor = NSTextView(frame: sheet.contentView!.bounds)
        sheet.contentView = sheetEditor
        readerWindow.beginSheet(sheet)
        sheet.makeKey()
        XCTAssertTrue(sheet.makeFirstResponder(sheetEditor))
        try assertNativeControlEditing(sheetEditor, in: sheet, focusItems: focusItems)
        XCTAssertEqual(store.focusedPane(in: reader.windowID), focus)
        readerWindow.endSheet(sheet)
        sheet.orderOut(nil)
        readerWindow.makeKeyAndOrderFront(nil)
        XCTAssertTrue(focusItems.allSatisfy(\.isEnabled))

        store.setTabPresentationMode(.horizontalTitlebar)
        settle(readerWindow)
        let split = try XCTUnwrap(readerWindow.contentViewController as? SplitViewController)
        let selector = try XCTUnwrap(findView(identifier: "workspaceSelector", in: split.titlebarTabsController.view) as? WorkspaceSelectorView)
        selector.testingShowPicker()
        let picker = selector.testingPicker
        let spaceID = try XCTUnwrap(store.activeWorkspaceID(in: reader.windowID))
        picker.beginRenaming(spaceID)
        settle(picker.testingPanel)
        let field = try XCTUnwrap(picker.activeNameField)
        let spaceEditor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        try assertNativeControlEditing(spaceEditor, in: picker.testingPanel, focusItems: focusItems)
        XCTAssertEqual(store.focusedPane(in: reader.windowID), focus)
        NSApp.sendEvent(makeKeyEvent(characters: "\r", keyCode: 36, window: picker.testingPanel))
        XCTAssertEqual(store.workspaces(in: reader.windowID).first?.name, "ab")
        XCTAssertNil(picker.activeNameField)
        picker.beginRenaming(spaceID)
        picker.activeNameField?.stringValue = "Discard"
        NSApp.sendEvent(makeKeyEvent(characters: "\u{1B}", keyCode: 53, window: picker.testingPanel))
        XCTAssertEqual(store.workspaces(in: reader.windowID).first?.name, "ab")
        picker.dismiss()
    }

    private func assertNativeControlEditing(_ editor: NSTextView, in window: NSWindow,
                                           focusItems: [NSMenuItem]) throws {
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertTrue(focusItems.allSatisfy { !$0.isEnabled })
        XCTAssertTrue(focusItems.allSatisfy { $0.keyEquivalent.isEmpty })
        editor.string = "abc def"
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        NSApp.sendEvent(makeKeyEvent(characters: "\u{08}", keyCode: 4,
                                    charactersIgnoringModifiers: "h", modifierFlags: [.control], window: window))
        XCTAssertEqual(editor.string, "ab def")
        NSApp.sendEvent(makeKeyEvent(characters: "\u{0B}", keyCode: 40,
                                    charactersIgnoringModifiers: "k", modifierFlags: [.control], window: window))
        XCTAssertEqual(editor.string, "ab")

        // Exercise the real menu routing so hiding Edit cannot silently disable text commands.
        let pasteboard = NSPasteboard.general
        let savedItems = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        defer {
            pasteboard.clearContents()
            let items = savedItems.map { representations in
                let item = NSPasteboardItem()
                for (type, data) in representations { item.setData(data, forType: type) }
                return item
            }
            pasteboard.writeObjects(items)
        }
        let menu = try XCTUnwrap(NSApp.mainMenu)
        for (key, code) in [("a", 0), ("c", 8), ("x", 7), ("v", 9)] {
            XCTAssertTrue(menu.performKeyEquivalent(with: makeKeyEvent(
                characters: key, keyCode: UInt16(code), modifierFlags: [.command], window: window)))
            switch key {
            case "a": XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 2))
            case "c": XCTAssertEqual(pasteboard.string(forType: .string), "ab")
            case "x": XCTAssertEqual(editor.string, "")
            case "v": XCTAssertEqual(editor.string, "ab")
            default: break
            }
        }
    }

    func testDockMenuOffersNewWindowAndOpen() throws {
        let delegate = AppDelegate()
        let menu = try XCTUnwrap(delegate.applicationDockMenu(NSApplication.shared))
        XCTAssertEqual(menu.items.map { $0.action?.description }, ["newWindow:", "openDocument:"])
        XCTAssertTrue(menu.items.allSatisfy { $0.target === delegate })
    }

    private func find(_ command: ShortcutCommand, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.representedObject as? ShortcutCommand == command { return item }
            if let submenu = item.submenu, let found = find(command, in: submenu) { return found }
        }
        return nil
    }

    private func settle(_ window: NSWindow) {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        window.layoutIfNeeded()
    }
}
