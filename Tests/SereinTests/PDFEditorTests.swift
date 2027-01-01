import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFEditorTests: XCTestCase {
    private func open(_ url: URL, in store: DocumentStore,
                      windowID: UUID? = nil) throws -> (MainWindowController, ReaderViewController) {
        _ = NSApplication.shared
        let id = windowID ?? store.defaultWindowID
        _ = try store.open(documentAt: url, in: id)
        store.setLeftSidebarVisible(false, in: id)
        store.setRightSidebarVisible(false, in: id)
        let main = MainWindowController(documentStore: store, windowID: id)
        let window = try XCTUnwrap(main.window)
        window.alphaValue = 0
        window.setContentSize(.init(width: 820, height: 580))
        window.orderBack(nil)
        window.layoutIfNeeded()
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        return (main, split.readerViewController)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testGripMovesToolbarInBothWindowsAndHidingKeepsTheActiveTool() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "dock", pages: ["First", "Last"])
        let (one, primary) = try open(url, in: store)
        let (two, secondary) = try open(url, in: store, windowID: store.createWindow())
        defer { one.close(); two.close() }
        let window = try XCTUnwrap(one.window)
        var config = store.appConfiguration
        store.onPDFToolbarChange = { [weak store] options in
            config.layout.pdfToolbar = options
            store?.updateAppConfiguration(config)
        }
        XCTAssertNil(primary.readingTools)
        XCTAssertNil(secondary.readingTools)
        one.editPDF(with: .rectangle)
        two.organizePages()
        let editor = try XCTUnwrap(one.pdfEditor)
        let organizer = try XCTUnwrap(secondary.overviewGridView.organizer)
        editor.strip.dock(in: CGRect(x: 0, y: 0, width: 240, height: 312))
        XCTAssertFalse(try XCTUnwrap(findView(identifier: "toolbarOverflow", in: editor.strip)).isHidden)
        XCTAssertFalse(try XCTUnwrap(findView(identifier: "edit.done", in: editor.strip)).isHidden)
        XCTAssertLessThan(editor.strip.frame.width, 240)
        primary.layoutPDFTools()
        let grip = try XCTUnwrap(findView(identifier: "toolbarGrip", in: editor.strip))
        let source = grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil)
        let destination = primary.pdfContainerView.convert(CGPoint(x: 5, y: 220), to: nil)
        grip.mouseDown(with: mouse(.leftMouseDown, source, window))
        grip.mouseDragged(with: mouse(.leftMouseDragged, destination, window))
        XCTAssertEqual(config.layout.pdfToolbar.edge, .bottom, "Do not persist until the drag ends")
        grip.mouseUp(with: mouse(.leftMouseUp, destination, window))
        window.layoutIfNeeded()
        two.window?.layoutIfNeeded()
        XCTAssertEqual(config.layout.pdfToolbar.edge, .left)
        XCTAssertLessThan(editor.strip.frame.minX, 20)
        XCTAssertLessThan(organizer.strip.frame.minX, 20)
        XCTAssertGreaterThan(organizer.strip.frame.height, organizer.strip.frame.width)
        store.onPDFToolbarChange?(.init(visibility: .hidden, edge: .right))
        XCTAssertTrue(organizer.strip.isHidden)
        XCTAssertTrue(editor.strip.isHidden)
        XCTAssertEqual(editor.tool, .rectangle)
        let menu = try XCTUnwrap(editor.menu(for: mouse(.rightMouseDown, source, window)))
        XCTAssertTrue(menu.items.contains { $0.representedObject as? PDFMarkupTool == .image })
        XCTAssertTrue(editor.handleKeyEvent(makeKeyEvent(characters: "\u{1b}", keyCode: 53, window: window)))
        XCTAssertNil(primary.pdfEditor)
        XCTAssertNil(editor.superview)
        XCTAssertNil(editor.strip.superview)
        store.onPDFToolbarChange?(.init(visibility: .always, edge: .right))
        XCTAssertNotNil(primary.readingTools)
        XCTAssertFalse(organizer.strip.isHidden)
        two.setAllPagesOverviewActive(false)
        XCTAssertNotNil(secondary.readingTools)
    }

    func testCustomEditingControlsRetainSelectionAndMenuToolTargets() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "edit-controls", pages: ["First"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        XCTAssertFalse(reader.canPerformPDFCommand(.finishPDFEditing))
        main.editPDF(with: .rectangle)
        let editor = try XCTUnwrap(main.pdfEditor)
        var config = store.appConfiguration
        config.commandLayout[.editingToolbar] = [.drawPDFInk, .selectPDFObject, .finishPDFEditing]
        config.commandLayout[.editorMenu] = [.drawPDFInk, .deletePDFObject, .addPDFText]
        let shortcut = KeyboardShortcut(key: "r", modifiers: [.option, .command])
        config.shortcuts.bindings[.drawPDFInk] = shortcut
        store.updateAppConfiguration(config)
        window.layoutIfNeeded()

        XCTAssertEqual(editor.tool, .rectangle)
        XCTAssertTrue(try XCTUnwrap(findView(identifier: "edit.rectangle", in: editor.strip)).isHidden)
        let buttons = editor.strip.subviews.compactMap { $0 as? ReaderCardButton }
            .filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(buttons.compactMap { $0.identifier?.rawValue }, ["edit.ink", "edit.select", "edit.done"])
        XCTAssertTrue(buttons.first?.toolTip?.contains(shortcut.displayString) == true)
        let point = editor.convert(CGPoint(x: 120, y: 180), to: nil)
        let event = mouse(.rightMouseDown, point, window)
        let menu = try XCTUnwrap(editor.menu(for: event))
        XCTAssertEqual(menu.items.compactMap(\.boundCommand), [.drawPDFInk, .addPDFText])
        XCTAssertEqual(menu.items.first?.keyEquivalent, shortcut.menuKeyEquivalent)
        XCTAssertEqual(menu.items.first?.representedObject as? PDFMarkupTool, .ink)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(editor.tool, .ink)
        XCTAssertFalse(reader.canPerformPDFCommand(.deletePDFObject))
        XCTAssertTrue(reader.canPerformPDFCommand(.pdfStyle))
        config.commandLayout[.editingToolbar] = []
        config.commandLayout[.editorMenu] = []
        store.updateAppConfiguration(config)
        XCTAssertTrue(editor.strip.isHidden)
        XCTAssertNil(editor.menu(for: event))
        XCTAssertNil(editor.menuAnchor)
        XCTAssertEqual(editor.tool, .ink)
        reader.performPDFCommand(.finishPDFEditing)
        XCTAssertNil(reader.pdfEditor)
    }

    func testTextEntryCancelSaveReopenChangeThenUndoFromAnotherWindow() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "typing", pages: ["First"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let (other, secondary) = try open(url, in: store, windowID: store.createWindow())
        defer { other.close() }
        let window = try XCTUnwrap(main.window)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        main.editPDF(with: .text)
        let editor = try XCTUnwrap(main.pdfEditor)
        let at = CGPoint(x: 40, y: 650)
        let point = reader.pdfView.convert(reader.pdfView.convert(at, from: page), to: nil)
        let host = try XCTUnwrap(window.contentView)
        XCTAssertTrue(host.hitTest(host.superview!.convert(point, from: nil)) === editor)
        editor.mouseDown(with: mouse(.leftMouseDown, point, window))
        let input = try XCTUnwrap(editor.draft?.view)
        input.string = "Discard"
        XCTAssertTrue(editor.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertFalse(try XCTUnwrap(store.activeSession).isDirty)
        editor.beginText(on: page, at: at)
        let text = try XCTUnwrap(editor.draft?.view)
        text.string = "签字确认"
        XCTAssertFalse(ReaderShortcutsController.shouldHandlePlainShortcut(for: text))
        try main.saveAnnotations()
        XCTAssertNil(editor.draft)
        let saved = try XCTUnwrap(PDFDocument(url: url))
        let mark = try XCTUnwrap(saved.page(at: 0)?.annotations.first)
        XCTAssertEqual(mark.markupTool, .text)
        XCTAssertEqual(mark.contents, "签字确认")
        let current = try XCTUnwrap(page.annotations.first)
        editor.beginText(on: page, at: at, editing: current)
        editor.draft?.view.string = "复核通过"
        main.editPDF()
        XCTAssertNil(reader.pdfEditor)
        XCTAssertEqual(secondary.pdfView.document?.page(at: 0)?.annotations.first?.contents, "复核通过")
        XCTAssertTrue(secondary.undoLastHighlight())
        XCTAssertEqual(page.annotations.first?.contents, "签字确认")
        XCTAssertTrue(reader.redoLastHighlight())
        XCTAssertEqual(page.annotations.first?.contents, "复核通过")
        main.editPDF(with: .text)
        main.pdfEditor?.beginText(on: page, at: CGPoint(x: 40, y: 540))
        main.pdfEditor?.draft?.view.string = "切换标签"
        _ = store.newBlankTab(in: main.windowID)
        XCTAssertNil(reader.pdfEditor)
        XCTAssertEqual(page.annotations.last?.contents, "切换标签")
    }

    func testComparisonDraftReturnsToOwnerOnCloseExitAndTabReplacement() throws {
        for operation in ["close", "exit", "switch"] {
            let store = makeIsolatedDocumentStore()
            let unrelated = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "other", pages: ["Other"]))
            let url = try TestPDFFixtures.makeSearchablePDF(named: "draft", pages: ["Owner"])
            let (main, _) = try open(url, in: store)
            defer { main.close() }
            let owner = try XCTUnwrap(store.activeSessionID(in: main.windowID))
            let window = try XCTUnwrap(main.window)
            window.setContentSize(.init(width: 1100, height: 670))
            window.layoutIfNeeded()
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            let workspace = split.readerWorkspaceViewController
            XCTAssertTrue(workspace.splitActivePane(layout: .sideBySide))
            window.layoutIfNeeded()
            let reader = workspace.activeReaderViewController()
            XCTAssertNotEqual(reader.displayedSessionID, owner)
            let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
            main.editPDF(with: .text)
            let editor = try XCTUnwrap(main.pdfEditor)
            editor.beginText(on: page, at: .init(x: 40, y: 182))
            editor.draft?.view.insertText(operation, replacementRange: .init(location: NSNotFound, length: 0))
            switch operation {
            case "close": main.requestCloseActiveSession()
            case "exit": workspace.exitSplit()
            default: store.activateTab(sessionID: unrelated.id, in: main.windowID)
            }
            XCTAssertNil(window.attachedSheet)
            XCTAssertEqual(page.annotations.compactMap(\.contents), [operation])
            XCTAssertTrue(try XCTUnwrap(store.session(for: owner)).isDirty)
            XCTAssertFalse(try XCTUnwrap(store.session(for: unrelated.id)).isDirty)
            XCTAssertTrue(store.undoLastHighlight(for: owner))
            XCTAssertTrue(page.annotations.isEmpty)
        }
    }

    func testAnnotationTableKeepsItsDeleteAndNavigationKeysWhileEditing() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "focus", pages: ["Highlighted line"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let id = try XCTUnwrap(reader.displayedSessionID)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        let selection = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 6)))
        store.noteHighlightsAdded(HighlightService.applyHighlight(to: selection), for: id)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        store.setRightSidebarVisible(true)
        let side = split.rightSidebarViewController
        side.setMode(.annotations)
        XCTAssertTrue(waitForChromeLayout(in: window))
        main.editPDF()
        let editor = try XCTUnwrap(main.pdfEditor)
        let mark = PDFMarkup.text("Keep me", at: .init(x: 55, y: 140), on: page, style: .init())
        editor.replace(nil, with: mark, on: page)
        let table = try XCTUnwrap(findDescendant(of: NSTableView.self, in: side.annotationsViewController.view))
        XCTAssertTrue(window.makeFirstResponder(table))
        table.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertNotNil(side.selectedAnnotationGroupID)
        XCTAssertTrue(editor.selected === mark)
        XCTAssertFalse(editor.handleKeyEvent(makeKeyEvent(characters: "\r", keyCode: 36, window: window)))
        XCTAssertFalse(editor.handleKeyEvent(makeKeyEvent(characters: "\u{f703}", keyCode: 124, window: window)))
        let delete = makeKeyEvent(characters: "\u{7f}", keyCode: 51, window: window)
        window.sendEvent(delete)
        XCTAssertEqual(page.annotations, [mark])
        XCTAssertTrue(window.makeFirstResponder(editor))
        window.sendEvent(delete)
        XCTAssertTrue(page.annotations.isEmpty)
    }

    func testExternalSavePreflightSubmitsOnlyTheTargetDocumentsDraft() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "send", pages: ["Send"])
        let (main, reader) = try open(url, in: store)
        let otherURL = try TestPDFFixtures.makeSearchablePDF(named: "stay", pages: ["Stay"])
        let (other, second) = try open(otherURL, in: store, windowID: store.createWindow())
        let delegate = AppDelegate()
        let menus = (NSApp.mainMenu, NSApp.windowsMenu)
        defer {
            NotificationCenter.default.removeObserver(delegate)
            main.close()
            other.close()
            (NSApp.mainMenu, NSApp.windowsMenu) = menus
        }
        delegate.installMenuForTesting(documentStore: store, controllers: [main, other])
        for (controller, target) in [(main, reader), (other, second)] {
            controller.editPDF(with: .text)
            let page = try XCTUnwrap(target.pdfView.document?.page(at: 0))
            controller.pdfEditor?.beginText(on: page, at: .init(x: 15, y: 320))
            controller.pdfEditor?.draft?.view.string = "Pending"
        }
        let id = try XCTUnwrap(reader.displayedSessionID)
        XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
        XCTAssertTrue(try XCTUnwrap(delegate.sessionAfterFinishingText(for: id)).isDirty)
        XCTAssertNil(main.pdfEditor?.draft)
        XCTAssertEqual(reader.pdfView.document?.page(at: 0)?.annotations.first?.contents, "Pending")
        XCTAssertEqual(other.pdfEditor?.draft?.view.string, "Pending")
        other.pdfEditor?.finishText(cancel: true)
    }

    func testOversizedPasteLeavesTheDraftAndClosingAStaleComparisonDoesNotDropInput() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "keep-input", pages: ["Page"])
        let (main, _) = try open(url, in: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController
        window.setContentSize(.init(width: 1100, height: 670))
        window.layoutIfNeeded()
        XCTAssertTrue(workspace.splitActivePane(layout: .sideBySide))
        window.layoutIfNeeded()
        let page = try XCTUnwrap(workspace.activeReaderViewController().pdfView.document?.page(at: 0))
        main.editPDF()
        let editor = try XCTUnwrap(main.pdfEditor)
        let note = PDFMarkup.text("First", at: .init(x: 10, y: 240), on: page, style: .init())
        editor.replace(nil, with: note, on: page)
        editor.beginText(on: page, at: .zero, editing: note)
        let field = try XCTUnwrap(editor.draft?.view)
        field.insertText("Draft", replacementRange: .init(location: 0, length: 5))
        field.insertText(String(repeating: "Too long\n", count: 1000), replacementRange: .init(location: 0, length: 5))
        XCTAssertEqual(field.string, "Draft")
        // A second viewport removed the edited object before the first one finished.
        page.removeAnnotation(note)
        XCTAssertFalse(workspace.closeFocusedPane())
        XCTAssertTrue(store.isSplitEnabled(in: main.windowID))
        XCTAssertEqual(editor.draft?.view.string, "Draft")
        if let alert = window.attachedSheet { window.endSheet(alert) }
        editor.finishText(cancel: true)
    }

    func testDraftStaysClearOfEachToolbarEdgeAndThePageCounter() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "fit", pages: ["First", "Last"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        main.editPDF(with: .text)
        let editor = try XCTUnwrap(reader.pdfEditor)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        let text = String(repeating: "在页面边缘粘贴多行文字，输入框需要避开工具栏。\n", count: 38)
        for edge in PDFToolbarOptions.Edge.allCases {
            var config = store.appConfiguration
            config.layout.pdfToolbar.edge = edge
            store.updateAppConfiguration(config)
            main.window?.layoutIfNeeded()
            let point = CGPoint(x: edge == .left ? 1 : 605, y: edge == .top ? 775 : 10)
            editor.beginText(on: page, at: point)
            let field = try XCTUnwrap(editor.draft?.view)
            field.insertText(text, replacementRange: .init(location: NSNotFound, length: 0))
            let scroll = try XCTUnwrap(field.enclosingScrollView)
            XCTAssertEqual(field.string, text)
            XCTAssertTrue(editor.bounds.contains(scroll.frame))
            XCTAssertFalse(scroll.frame.intersects(editor.strip.frame))
            XCTAssertFalse(scroll.frame.intersects(reader.pdfContainerView.statusBar.frame))
            editor.finishText(cancel: true)
        }
    }

    func testCanvasInputAndMinimumImageEdgeSurviveEditing() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "image", pages: ["First"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            mouse(type, reader.pdfView.convert(reader.pdfView.convert(point, from: page), to: nil), window)
        }
        let center = CGPoint(x: 300, y: 400)
        let click = event(.leftMouseDown, center)
        XCTAssertTrue(reader.pointerEventIsOverPDFContent(click))
        main.editPDF()
        let editor = try XCTUnwrap(main.pdfEditor)
        XCTAssertTrue(reader.pointerEventIsOverPDFContent(click))
        editor.beginText(on: page, at: center)
        let field = try XCTUnwrap(editor.draft?.view)
        let point = field.convert(.init(x: 12, y: 8), to: nil)
        XCTAssertFalse(reader.pointerEventIsOverPDFContent(mouse(.leftMouseDown, point, window)))
        editor.finishText(cancel: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 240, height: 24, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let stamp = PDFMarkup.image(try XCTUnwrap(context.makeImage()), centeredAt: center, on: page)
        editor.replace(nil, with: stamp, on: page)
        let b = stamp.bounds
        let end = CGPoint(x: b.minX + 4, y: b.minY + 4)
        editor.mouseDown(with: event(.leftMouseDown, .init(x: b.maxX, y: b.maxY)))
        editor.mouseDragged(with: event(.leftMouseDragged, end))
        editor.mouseUp(with: event(.leftMouseUp, end))
        XCTAssertEqual(stamp.bounds.height, 6, accuracy: 0.01)
        XCTAssertEqual(stamp.bounds.width, 60, accuracy: 0.01)
    }

    func testOnlyEditedPageIsInvalidatedAndSavingDoesNotRerender() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "edit", pages: ["One", "Two", "Three"])
        let otherURL = try TestPDFFixtures.makeSearchablePDF(named: "other", pages: ["Unrelated"])
        let (main, reader) = try open(url, in: store)
        let (mirror, second) = try open(url, in: store, windowID: store.createWindow())
        let (other, third) = try open(otherURL, in: store, windowID: store.createWindow())
        let same = second.overviewGridView, unrelated = third.overviewGridView
        defer {
            for grid in [same, unrelated] { grid.testingRendersSuspended = false }
            other.close()
            mirror.close()
            main.close()
        }
        for controller in [mirror, other] {
            controller.setAllPagesOverviewActive(true)
            controller.window?.layoutIfNeeded()
        }
        for grid in [same, unrelated] {
            grid.testingFlushRenders()
            XCTAssertFalse(grid.testingThumbnailImageIndices.isEmpty)
            grid.testingRendersSuspended = true
        }
        let id = try XCTUnwrap(reader.displayedSessionID)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        let text = PDFMarkup.text("Move", at: .init(x: 40, y: 140), on: page, style: .init())
        try store.replaceMarkup(nil, with: text, on: page, for: id)
        for _ in 0..<6 {
            try store.moveMarkup(text, to: text.bounds.offsetBy(dx: 1, dy: 0), on: page, for: id)
        }
        XCTAssertEqual(same.testingPendingRenderIndices, [0])
        XCTAssertTrue(unrelated.testingPendingRenderIndices.isEmpty)
        same.testingRendersSuspended = false
        same.testingFlushRenders()
        same.testingRendersSuspended = true
        try store.saveAnnotations(for: id)
        XCTAssertTrue(same.testingPendingRenderIndices.isEmpty)
        XCTAssertTrue(unrelated.testingPendingRenderIndices.isEmpty)
    }

    func testLiveMenuAndPaletteSaveTypedTextBeforeReturn() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "menu-draft", pages: ["Draft"])
        let (main, reader) = try open(url, in: store)
        let app = NSApplication.shared
        let previousMenu = app.mainMenu, previousWindows = app.windowsMenu
        let delegate = AppDelegate()
        let window = try XCTUnwrap(main.window)
        defer {
            NotificationCenter.default.removeObserver(delegate)
            main.close()
            app.mainMenu = previousMenu
            app.windowsMenu = previousWindows
        }
        delegate.installMenuForTesting(documentStore: store, controllers: [main])
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        let menu = try XCTUnwrap(app.mainMenu)
        let tools: [ShortcutCommand] = [.editPDF, .mergePDFs, .organizePages, .addPDFText, .signPDF, .drawPDFInk,
                                        .insertPDFImage, .drawPDFRectangle, .drawPDFEllipse, .drawPDFArrow,
                                        .exportEditableCopy, .exportFixedCopy, .exportCleanCopy]
        let commands = delegate.availableCommandPaletteCommands(targetWindowID: main.windowID).map(\.command)
        for tool in tools { XCTAssertTrue(commands.contains(tool), tool.rawValue) }
        let toggle = makeKeyEvent(characters: "e", keyCode: 14, modifierFlags: .command, window: window)
        XCTAssertTrue(menu.performKeyEquivalent(with: toggle))
        let editor = try XCTUnwrap(main.pdfEditor)
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        editor.beginText(on: page, at: .init(x: 82, y: 350))
        let draft = try XCTUnwrap(editor.draft?.view)
        draft.insertText("不按回车直接保存", replacementRange: NSRange(location: NSNotFound, length: 0))
        let save = try XCTUnwrap(delegate.configuredMenuItem(for: .saveAnnotations, in: menu))
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(menu.performKeyEquivalent(with: makeKeyEvent(characters: "s", keyCode: 1, modifierFlags: .command, window: window)))
        XCTAssertFalse(save.isEnabled)
        XCTAssertNil(editor.draft)
        XCTAssertEqual(PDFDocument(url: url)?.page(at: 0)?.annotations.first?.contents, "不按回车直接保存")
        XCTAssertTrue(menu.performKeyEquivalent(with: toggle))
        XCTAssertNil(main.pdfEditor)
    }

    func testDrawingOnRotatedPageUsesPageCoordinatesAndOneUndoStep() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "rotate", pages: ["First"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        let id = try XCTUnwrap(reader.displayedSessionID)
        try store.editPages(.rotate([0], clockwise: true), for: id)
        window.layoutIfNeeded()
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        main.editPDF(with: .rectangle)
        let editor = try XCTUnwrap(main.pdfEditor)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            reader.pdfView.convert(reader.pdfView.convert(CGPoint(x: x, y: y), from: page), to: nil)
        }
        editor.mouseDown(with: mouse(.leftMouseDown, point(170, 220), window))
        editor.mouseDragged(with: mouse(.leftMouseDragged, point(205, 240), window))
        editor.mouseDragged(with: mouse(.leftMouseDragged, point(280, 290), window))
        editor.mouseUp(with: mouse(.leftMouseUp, point(280, 290), window))
        let mark = try XCTUnwrap(editor.selected)
        XCTAssertEqual(mark.markupTool, .rectangle)
        XCTAssertEqual(mark.bounds.minX, 170, accuracy: 0.01)
        XCTAssertEqual(mark.bounds.minY, 220, accuracy: 0.01)
        XCTAssertEqual(mark.bounds.width, 110, accuracy: 0.01)
        XCTAssertEqual(mark.bounds.height, 70, accuracy: 0.01)
        editor.undo()
        XCTAssertTrue(page.annotations.isEmpty)
        editor.redo()
        XCTAssertTrue(page.annotations.first === mark)
        editor.select(mark)
        let before = editor.convertFromPage(mark.bounds, page: page)
        let key = makeKeyEvent(characters: "\u{f703}", keyCode: 124, modifierFlags: [.shift], window: window)
        XCTAssertTrue(editor.handleKeyEvent(key))
        let after = editor.convertFromPage(mark.bounds, page: page)
        XCTAssertEqual(after.minX - before.minX, 10 * reader.pdfView.scaleFactor, accuracy: 0.01)
        XCTAssertTrue(editor.handleKeyEvent(makeKeyEvent(characters: "\u{7f}", keyCode: 51, window: window)))
        XCTAssertTrue(page.annotations.isEmpty)
        editor.undo()
        XCTAssertTrue(page.annotations.first === mark)
    }

    func testMovingSignatureStrokeAndArrowUpdatesTheirStoredGeometry() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "stored-positions", pages: ["First"])
        let (main, reader) = try open(url, in: store)
        defer { main.close() }
        let page = try XCTUnwrap(reader.pdfView.document?.page(at: 0))
        main.editPDF()
        let editor = try XCTUnwrap(main.pdfEditor)
        let box = page.bounds(for: .cropBox)
        let points: [CGPoint] = [.init(x: 30, y: 68), .init(x: 65, y: 42), .init(x: 86, y: 64)]
        let line = try XCTUnwrap(PDFMarkup.drawing(.arrow, points: points, in: box, style: PDFMarkupStyle()))
        let ink = try XCTUnwrap(PDFMarkup.drawing(.ink, points: points, in: box, style: PDFMarkupStyle()))
        let sign = try XCTUnwrap(PDFMarkup.signature([points], centeredAt: .init(x: 200, y: 260), on: page, style: PDFMarkupStyle()))
        for mark in [line, ink, sign] {
            editor.replace(nil, with: mark, on: page)
            editor.setBounds(mark.bounds.offsetBy(dx: 190, dy: 105), for: mark)
            editor.applyStyle(PDFMarkupStyle(), for: try XCTUnwrap(mark.markupTool))
        }
        try main.saveAnnotations()
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let marks = try XCTUnwrap(reopened.page(at: 0)?.annotations)
        XCTAssertEqual(marks.compactMap(\.markupTool), [.arrow, .ink, .signature])
        let arrow = try XCTUnwrap(marks.first)
        XCTAssertEqual(arrow.startPoint, line.startPoint)
        XCTAssertEqual(arrow.endPoint, line.endPoint)
        for mark in marks.dropFirst() {
            let path = try XCTUnwrap(mark.paths?.first)
            XCTAssertTrue(CGRect(origin: .zero, size: mark.bounds.size).contains(path.bounds))
        }
    }

    func testSignaturePersistenceUsesLocalOptInAndRemovalKeepsPlacedInk() throws {
        _ = NSApplication.shared
        let suite = "Serein.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = PDFSignatureStore(defaults: defaults)
        let signature = try XCTUnwrap(PDFSignature(strokes: [[.zero, .init(x: 30, y: 18), .init(x: 90, y: 2)]]))
        let controller = try PDFSignatureController(store: library)
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.remember.state, .off)
        XCTAssertTrue(try library.read().isEmpty)
        try library.save(signature)
        let second = try PDFSignatureController(store: library)
        second.loadViewIfNeeded()
        XCTAssertEqual(second.pad.strokes, signature.strokes)
        XCTAssertFalse(second.pad.isDrawingEnabled)
        let page = PDFPage()
        page.setBounds(CGRect(x: 20, y: 12, width: 600, height: 800), for: .cropBox)
        let mark = try XCTUnwrap(PDFMarkup.signature(second.pad.strokes, centeredAt: .zero,
            on: page, style: PDFMarkupStyle()))
        try library.remove(signature.id)
        XCTAssertTrue(try library.read().isEmpty)
        XCTAssertEqual(mark.markupTool, .signature)
        XCTAssertEqual(mark.paths?.count, 1)
        XCTAssertEqual(mark.bounds.minX, 20)
    }
}
