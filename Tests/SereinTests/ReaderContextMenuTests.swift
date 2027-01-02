import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class ReaderContextMenuTests: XCTestCase {
    func testBlankMenuHidesIrrelevantActionsAndNativePDFControls() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let menu = try fixture.menu(at: CGPoint(x: 300, y: 300))
        XCTAssertFalse(menu.allowsContextMenuPlugIns)
        if #available(macOS 15.2, *) { XCTAssertFalse(menu.automaticallyInsertsWritingToolsItems) }
        XCTAssertEqual(titles(menu), ["Copy Area…", "Copy Page as Image", "Send Page Image to Codex"])
        XCTAssertTrue(menu.items.filter { !$0.isSeparatorItem }.allSatisfy(\.isEnabled))
        XCTAssertFalse(menu.items.last?.isSeparatorItem == true)
        XCTAssertFalse(menu.items.first?.isSeparatorItem == true)
    }

    func testFlatSelectionMenuCopiesAndMarksTheOriginalSelection() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let selection = try fixture.selection("alpha")
        fixture.reader.pdfView.currentSelection = selection
        let menu = try fixture.menu(over: selection)
        XCTAssertEqual(titles(menu), ["Copy", "Copy as LaTeX", "Translate…", "Highlight", "Underline",
                                      "Strikethrough", "Add Comment", "Copy Area…", "Send Selection to Codex"])
        let highlight = try XCTUnwrap(menu.item(withTitle: "Highlight"))
        let copy = try XCTUnwrap(menu.item(withTitle: "Copy"))
        XCTAssertEqual(copy.keyEquivalent, "c")
        XCTAssertEqual(copy.keyEquivalentModifierMask, [.command])
        let latex = try XCTUnwrap(menu.item(withTitle: "Copy as LaTeX"))
        XCTAssertEqual(latex.keyEquivalent, "c")
        XCTAssertEqual(latex.keyEquivalentModifierMask, [.command, .option, .shift])
        fixture.reader.pdfView.currentSelection = try fixture.selection("beta")
        preservingClipboard {
            menu.performActionForItem(at: menu.index(of: copy))
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), "alpha")
        }
        let translate = try XCTUnwrap(menu.item(withTitle: "Translate…"))
        let controller = try XCTUnwrap(translate.target as? ReaderAnnotationInteractionController)
        var translated: String?
        controller.onTranslateSelectionRequested = { translated = $0.string }
        menu.performActionForItem(at: menu.index(of: translate))
        XCTAssertEqual(translated, "alpha")
        menu.performActionForItem(at: menu.index(of: highlight))
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.snippet, "alpha")
    }

    func testPermissionsHideCopyAndAnnotationActionsIndependently() throws {
        // PDF permission flags: commenting (bit 6) and content copying (bit 4).
        for (permissions, expected) in [
            (1 << 6, ["Highlight", "Underline", "Strikethrough", "Add Comment"]),
            (1 << 4, ["Copy", "Copy as LaTeX", "Translate…", "Copy Area…", "Send Selection to Codex"]),
        ] {
            let fixture = try Fixture(permissions: permissions)
            defer { fixture.window.close() }
            let selection = try fixture.selection("alpha")
            fixture.reader.pdfView.currentSelection = selection
            XCTAssertEqual(titles(try fixture.menu(over: selection)), expected)
            XCTAssertEqual(fixture.reader.canPerformContextCommand(.copySelection, at: .zero), permissions == 1 << 4)
            XCTAssertEqual(fixture.reader.canPerformContextCommand(.copyArea, at: .zero), permissions == 1 << 4)
        }
    }

    func testSelectionLayoutAndBindingsDoNotChangeShortcutTargets() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader
        var config = fixture.store.appConfiguration
        config.commandLayout[.selectionMenu] = [.underlineSelection, .copySelection]
        config.shortcuts.bindings[.copySelection] = KeyboardShortcut(key: "y", modifiers: [.command, .shift])
        fixture.store.updateAppConfiguration(config)
        let text = try fixture.selection("alpha")
        reader.pdfView.currentSelection = text
        let menu = try fixture.menu(over: text)
        XCTAssertEqual(titles(menu), ["Underline", "Copy"])
        let copy = try XCTUnwrap(menu.item(withTitle: "Copy"))
        XCTAssertEqual(copy.keyEquivalent, "y")
        XCTAssertEqual(copy.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertTrue(reader.canPerformContextCommand(.copySelection, at: .zero))
        preservingClipboard {
            reader.performContextCommand(.copySelection, at: .zero)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), "alpha")
        }
        reader.performContextCommand(.copyArea, at: .zero)
        XCTAssertTrue(reader.pdfContainerView.areaSelectionOverlay.isSelecting)
        reader.pdfContainerView.areaSelectionOverlay.cancel()
        XCTAssertEqual(titles(try fixture.menu(at: CGPoint(x: 300, y: 300))),
                       ["Copy Area…", "Copy Page as Image", "Send Page Image to Codex"])
    }

    func testRightClickOutsideSelectionDoesNotReuseStaleText() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        fixture.reader.pdfView.currentSelection = try fixture.selection("alpha")
        let blank = try fixture.menu(at: CGPoint(x: 300, y: 300))
        XCTAssertNil(blank.item(withTitle: "Copy"))
        XCTAssertNil(blank.item(withTitle: "Translate…"))
        XCTAssertNil(blank.item(withTitle: "Highlight"))
        let target = try fixture.selection("beta")
        let text = try fixture.menu(over: target)
        var sent: String?
        fixture.reader.onSendSelectionToCodexRequested = { sent = $0 }
        let item = try XCTUnwrap(text.item(withTitle: "Send Selection to Codex"))
        text.performActionForItem(at: text.index(of: item))
        XCTAssertEqual(sent, "beta")
    }

    func testExternalLinkKeepsBrowserActionAndCopiesTheClickedURL() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        fixture.reader.pdfView.currentSelection = try fixture.selection("alpha")
        let link = PDFAnnotation(bounds: CGRect(x: 200, y: 300, width: 100, height: 30), forType: .link, withProperties: nil)
        let url = try XCTUnwrap(URL(string: "https://example.com/paper?section=2"))
        link.url = url
        fixture.page.addAnnotation(link)
        let menu = try fixture.menu(at: CGPoint(x: 220, y: 310))
        XCTAssertEqual(titles(menu), ["Open in Browser", "Copy Link", "Copy Area…"])
        let open = try XCTUnwrap(menu.item(withTitle: "Open in Browser"))
        let controller = try XCTUnwrap(open.target as? ReaderAnnotationInteractionController)
        var opened: URL?
        controller.openURL = { opened = $0; return true }
        menu.performActionForItem(at: menu.index(of: open))
        XCTAssertEqual(opened, url)
        let point = try fixture.mouse(.mouseMoved, at: link.bounds).locationInWindow
        XCTAssertTrue(fixture.reader.canPerformContextCommand(.openLink, at: point))
        XCTAssertFalse(fixture.reader.canPerformContextCommand(.openLink, at: .zero))
        opened = nil
        fixture.reader.performContextCommand(.openLink, at: point)
        XCTAssertEqual(opened, url)
        let copy = try XCTUnwrap(menu.item(withTitle: "Copy Link"))
        preservingClipboard {
            menu.performActionForItem(at: menu.index(of: copy))
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), url.absoluteString)
            NSPasteboard.general.clearContents()
            fixture.reader.performContextCommand(.copyLink, at: point)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), url.absoluteString)
        }
    }

    func testClickOnMarkedURLStillOpensTheLinkAndDragSelectsText() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let selection = try fixture.selection("alpha")
        let bounds = selection.bounds(for: fixture.page)
        let link = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
        let url = try XCTUnwrap(URL(string: "https://example.org/article"))
        link.url = url
        fixture.page.addAnnotation(link)
        fixture.store.noteHighlightsAdded(HighlightService.applyHighlight(to: selection), for: fixture.sessionID)
        var opened: [URL] = []
        let reader = fixture.reader
        reader.annotationInteraction.openURL = { opened.append($0); return true }
        reader.pdfView.mouseDown(with: try fixture.mouse(.leftMouseDown, at: bounds))
        reader.pdfView.mouseUp(with: try fixture.mouse(.leftMouseUp, at: bounds))
        XCTAssertEqual(opened, [url])
        XCTAssertNil(reader.annotationInteraction.colorTools)
        let end = try fixture.selection("gamma").bounds(for: fixture.page)
        reader.pdfView.mouseDown(with: try fixture.mouse(.leftMouseDown, at: bounds))
        reader.pdfView.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: end))
        reader.pdfView.mouseUp(with: try fixture.mouse(.leftMouseUp, at: end))
        XCTAssertEqual(opened, [url])
        XCTAssertTrue(try XCTUnwrap(reader.pdfView.currentSelection?.string).contains("beta"))
    }

    func testRestrictedMarkCanBeReadButNotEditedOrTranslatedIntoAPDFNote() throws {
        let fixture = try Fixture(permissions: 1 << 4, existingNote: true)
        defer { fixture.window.close() }
        let selection = try fixture.selection("alpha")
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.comment, "Existing note")
        let interaction = fixture.reader.annotationInteraction
        interaction.handlePointerMoved(try fixture.mouse(.mouseMoved, at: selection.bounds(for: fixture.page)))
        XCTAssertFalse(interaction.addOrEditComment())
        let deadline = Date().addingTimeInterval(1)
        while interaction.testingCommentPanel == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        let panel = try XCTUnwrap(interaction.testingCommentPanel)
        panel.editor.cardView.onPress?()
        XCTAssertFalse(panel.editor.isEditing)
        let translation = try SelectionTranslation(selection: selection, sessionID: fixture.sessionID, documentStore: fixture.store)
        translation.complete(translation.request, with: .success("译文"))
        let content = TranslationPanelContent()
        content.display(translation)
        XCTAssertFalse(content.addButton.isEnabled)
        XCTAssertThrowsError(try translation.addAnnotation()) { error in
            guard case PDFToolError.restricted = error else { return XCTFail("Unexpected \(error)") }
        }
    }

    func testInternalLinkUsesExistingNavigationCallback() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let destination = PDFDestination(page: fixture.page, at: CGPoint(x: 40, y: 100))
        let link = PDFAnnotation(bounds: CGRect(x: 200, y: 300, width: 100, height: 30), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: destination)
        fixture.page.addAnnotation(link)
        let menu = try fixture.menu(at: CGPoint(x: 220, y: 310))
        XCTAssertEqual(titles(menu), ["Open Link", "Copy Area…"])
        var navigated: PDFDestination?
        fixture.reader.pdfView.onInternalLinkNavigationRequested = { navigated = $0; return true }
        let item = try XCTUnwrap(menu.item(withTitle: "Open Link"))
        menu.performActionForItem(at: menu.index(of: item))
        XCTAssertTrue(navigated?.page === fixture.page)
        XCTAssertEqual(navigated?.point, destination.point)
        let point = try fixture.mouse(.mouseMoved, at: link.bounds).locationInWindow
        XCTAssertFalse(fixture.reader.canPerformContextCommand(.copyLink, at: point))
        navigated = nil
        fixture.reader.performContextCommand(.openLink, at: point)
        XCTAssertTrue(navigated?.page === fixture.page)
    }

    func testOnlyClickShowsThePaletteAndRecoloringIsUndoable() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader, store = fixture.store
        reader.pdfView.currentSelection = try fixture.selection("beta")
        XCTAssertTrue(reader.triggerAnnotationShortcut(.highlight))
        let annotation = try XCTUnwrap(fixture.page.annotations.first)
        let interaction = reader.annotationInteraction
        XCTAssertNil(interaction.colorTools)
        interaction.handlePointerMoved(try fixture.mouse(.mouseMoved, at: annotation.bounds))
        XCTAssertNil(interaction.colorTools)
        try fixture.clickMark(at: annotation.bounds)
        let tools = try XCTUnwrap(interaction.colorTools)
        tools.layoutSubtreeIfNeeded()
        let rect = reader.pdfView.convert(annotation.bounds, from: fixture.page)
        XCTAssertFalse(tools.convert(tools.bounds, to: reader.pdfView).intersects(rect))
        let chosen = try XCTUnwrap(findView(identifier: "highlightSwatch5", in: tools) as? NSButton)
        XCTAssertTrue(chosen.sendAction(try XCTUnwrap(chosen.action), to: chosen.target))
        XCTAssertNil(interaction.colorTools)
        XCTAssertEqual(reader.currentHighlightColor, .purple)
        XCTAssertEqual(store.annotationGroups(for: fixture.sessionID).first?.color, .purple)
        XCTAssertTrue(reader.undoLastHighlight())
        XCTAssertEqual(store.annotationGroups(for: fixture.sessionID).first?.color, .pink)
        XCTAssertEqual(reader.currentHighlightColor, .purple)
        XCTAssertTrue(reader.redoLastHighlight())
        XCTAssertEqual(store.annotationGroups(for: fixture.sessionID).first?.color, .purple)
        reader.triggerAnnotationShortcut(.highlight)
        XCTAssertNil(interaction.colorTools)
        reader.exitHighlightMode()
        try fixture.clickMark(at: annotation.bounds)
        XCTAssertNotNil(interaction.colorTools)
        XCTAssertTrue(fixture.window.exitTransientReaderState())
        XCTAssertNil(interaction.colorTools)
        let shortcuts = ReaderShortcutsController(shortcutsProvider: { [:] }, handlerProvider: { [:] })
        let window = try XCTUnwrap(fixture.window.window)
        let key = makeKeyEvent(characters: "6")
        XCTAssertFalse(shortcuts.handleShortcutEvent(for: key, in: window))
        try fixture.clickMark(at: annotation.bounds)
        XCTAssertTrue(shortcuts.handleShortcutEvent(for: key, in: window))
        XCTAssertNil(interaction.colorTools)
        XCTAssertEqual(store.annotationGroups(for: fixture.sessionID).first?.color, .orange)
        XCTAssertEqual(reader.currentHighlightColor, .orange)
        XCTAssertFalse(shortcuts.handleShortcutEvent(for: key, in: window))
    }

    func testClickKeepsItsPageTargetWhenZoomChangesBeforeMouseUp() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader
        let view = reader.pdfView
        view.currentSelection = try fixture.selection("beta")
        XCTAssertTrue(reader.triggerAnnotationShortcut(.highlight))
        let mark = try XCTUnwrap(fixture.page.annotations.first)
        let up = try fixture.mouse(.leftMouseUp, at: mark.bounds)
        view.mouseDown(with: try fixture.mouse(.leftMouseDown, at: mark.bounds))
        XCTAssertNil(reader.annotationInteraction.colorTools)
        view.scaleFactor *= 0.75
        view.layoutDocumentView()
        let oldPoint = view.convert(up.locationInWindow, from: nil)
        let shown = view.convert(mark.bounds, from: fixture.page)
        XCTAssertTrue(view.visibleRect.intersects(shown))
        XCTAssertFalse(shown.contains(oldPoint))
        view.mouseUp(with: up)
        XCTAssertNotNil(reader.annotationInteraction.colorTools)
    }

    func testDragFromMarkedTextSelectsAndDoubleClickStillEditsTheComment() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader
        reader.pdfView.currentSelection = try fixture.selection("alpha")
        XCTAssertTrue(reader.triggerAnnotationShortcut(.highlight))
        let start = try XCTUnwrap(fixture.page.annotations.first?.bounds)
        let end = try fixture.selection("gamma").bounds(for: fixture.page)
        reader.pdfView.mouseDown(with: try fixture.mouse(.leftMouseDown, at: start))
        reader.pdfView.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: end))
        reader.pdfView.mouseUp(with: try fixture.mouse(.leftMouseUp, at: end))
        XCTAssertTrue(try XCTUnwrap(reader.pdfView.currentSelection?.string).contains("beta"))
        XCTAssertNil(reader.annotationInteraction.colorTools)
        reader.pdfView.mouseDown(with: try fixture.mouse(.leftMouseDown, at: start, clicks: 2))
        XCTAssertTrue(reader.annotationInteraction.testingCommentPanel?.editor.isEditing == true)
        XCTAssertNil(reader.annotationInteraction.colorTools)
        reader.annotationInteraction.dismissCommentEditor()
    }

    func testPaletteCannotApplyToReplacementDocument() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader
        reader.pdfView.currentSelection = try fixture.selection("alpha")
        XCTAssertTrue(reader.triggerAnnotationShortcut(.highlight))
        let start = try XCTUnwrap(fixture.page.annotations.first?.bounds)
        reader.pdfView.mouseDown(with: try fixture.mouse(.leftMouseDown, at: start))
        reader.pdfView.mouseUp(with: try fixture.mouse(.leftMouseUp, at: start))
        let bar = try XCTUnwrap(reader.annotationInteraction.colorTools)
        let delete = try XCTUnwrap(findView(identifier: "highlightDelete", in: bar) as? NSButton)
        _ = try fixture.store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "replacement", pages: ["Other"]))
        XCTAssertNil(reader.annotationInteraction.colorTools)
        _ = delete.sendAction(try XCTUnwrap(delete.action), to: delete.target)
        XCTAssertEqual(fixture.page.annotations.count, 1)
        XCTAssertFalse(try XCTUnwrap(fixture.store.activeSession).isDirty)
    }

    func testAnnotationMenuCanRecolorAndDeleteClickedGroup() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let selection = try fixture.selection("beta")
        let records = HighlightService.applyHighlight(to: selection)
        fixture.store.noteHighlightsAdded(records, for: fixture.sessionID)
        fixture.reader.pdfView.currentSelection = try fixture.selection("alpha")
        let menu = try fixture.menu(over: selection)
        XCTAssertEqual(titles(menu), ["Copy Snippet", "Edit Comment", "Color", "Delete Annotation", "Copy Area…"])
        let colors = try XCTUnwrap(menu.item(withTitle: "Color")?.submenu)
        let green = try XCTUnwrap(colors.item(withTitle: "Green"))
        colors.performActionForItem(at: colors.index(of: green))
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.color, .green)
        XCTAssertTrue(try XCTUnwrap(fixture.store.session(for: fixture.sessionID)).isDirty)
        let delete = try XCTUnwrap(menu.item(withTitle: "Delete Annotation"))
        menu.performActionForItem(at: menu.index(of: delete))
        XCTAssertTrue(fixture.store.annotationGroups(for: fixture.sessionID).isEmpty)
    }

    func testPaletteKeepsSourcePointAndContinuousColorDoesNotModifyHoveredMark() throws {
        let fixture = try Fixture(showWindow: false)
        defer { fixture.window.close() }
        let delegate = AppDelegate()
        delegate.documentStore = fixture.store
        let id = fixture.window.windowID
        delegate.mainWindowControllers[id] = fixture.window
        let selection = try fixture.selection("beta")
        fixture.store.noteHighlightsAdded(HighlightService.applyHighlight(to: selection), for: fixture.sessionID)
        let point = try fixture.mouse(.mouseMoved, at: selection.bounds(for: fixture.page)).locationInWindow
        let original = try XCTUnwrap(fixture.store.annotationGroups(for: fixture.sessionID).first)
        fixture.reader.triggerAnnotationShortcut(.highlight)
        let target = CommandPaletteController.Target(windowID: id, sessionID: fixture.sessionID, point: point)
        delegate.invokePaletteCommand(.highlightColorGreen, target: target)
        XCTAssertEqual(fixture.reader.currentHighlightColor, .green)
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.color, original.color)
        fixture.reader.exitHighlightMode()
        delegate.invokePaletteCommand(.removeHighlight, target: .init(windowID: id, sessionID: UUID(), point: point))
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).count, 1)
        delegate.invokePaletteCommand(.removeHighlight, target: target)
        XCTAssertTrue(fixture.store.annotationGroups(for: fixture.sessionID).isEmpty)
    }

    func testColorLayoutKeepsOriginalSwatchAndSelectedMarkTarget() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let reader = fixture.reader
        var config = fixture.store.appConfiguration
        config.commandLayout[.colorMenu] = [.highlightColorPurple, .highlightColorGreen]
        config.shortcuts.bindings[.highlightColorPurple] = KeyboardShortcut(key: "v", modifiers: [.option, .shift])
        fixture.store.updateAppConfiguration(config)
        let text = try fixture.selection("beta")
        fixture.store.noteHighlightsAdded(HighlightService.applyHighlight(to: text), for: fixture.sessionID)
        let menu = try fixture.menu(over: text)
        let colors = try XCTUnwrap(menu.item(withTitle: "Color")?.submenu)
        XCTAssertEqual(titles(colors), ["Purple", "Green"])
        XCTAssertEqual(colors.items.first?.keyEquivalent, "v")
        XCTAssertEqual(colors.items.first?.keyEquivalentModifierMask, [.option, .shift])
        colors.performActionForItem(at: 0)
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.color, .purple)
        try fixture.clickMark(at: text.bounds(for: fixture.page))
        XCTAssertTrue(reader.canPerformContextCommand(.chooseHighlightColor, at: .zero))
        XCTAssertTrue(reader.canPerformContextCommand(.copySnippet, at: .zero))
        preservingClipboard {
            reader.performContextCommand(.copySnippet, at: .zero)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), "beta")
        }
        XCTAssertFalse(reader.canPerformContextCommand(.copySnippet, at: .zero))
        let point = try fixture.mouse(.mouseMoved, at: text.bounds(for: fixture.page)).locationInWindow
        reader.performContextCommand(.highlightColorGreen, at: point)
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.sessionID).first?.color, .green)
    }

    func testStaleMenuCannotAnnotateTranslateOrStartAreaCopyInAnotherDocument() throws {
        let fixture = try Fixture()
        defer { fixture.window.close() }
        let selection = try fixture.selection("alpha")
        fixture.reader.pdfView.currentSelection = selection
        let menu = try fixture.menu(over: selection)
        let highlight = try XCTUnwrap(menu.item(withTitle: "Highlight"))
        let translate = try XCTUnwrap(menu.item(withTitle: "Translate…"))
        let controller = try XCTUnwrap(translate.target as? ReaderAnnotationInteractionController)
        var translations = 0
        var sends = 0
        controller.onTranslateSelectionRequested = { _ in translations += 1 }
        fixture.reader.onSendSelectionToCodexRequested = { _ in sends += 1 }
        let replacement = try EmbeddedImagePDFFixture.document(content: "")
        fixture.reader.pdfView.setReaderDocument(replacement)
        menu.performActionForItem(at: menu.index(of: highlight))
        let latex = try XCTUnwrap(menu.item(withTitle: "Copy as LaTeX"))
        menu.performActionForItem(at: menu.index(of: latex))
        XCTAssertNil(fixture.reader.pdfView.mathCopyTask)
        menu.performActionForItem(at: menu.index(of: translate))
        let area = try XCTUnwrap(menu.item(withTitle: "Copy Area…"))
        menu.performActionForItem(at: menu.index(of: area))
        let send = try XCTUnwrap(menu.item(withTitle: "Send Selection to Codex"))
        menu.performActionForItem(at: menu.index(of: send))
        XCTAssertFalse(try XCTUnwrap(fixture.reader.pdfView.areaSelectionOverlay).isSelecting)
        XCTAssertEqual(translations, 0)
        XCTAssertEqual(sends, 0)
        XCTAssertTrue(fixture.page.annotations.isEmpty)
        XCTAssertTrue(try XCTUnwrap(replacement.page(at: 0)).annotations.isEmpty)
    }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.filter { !$0.isSeparatorItem }.map(\.title) }

    private func preservingClipboard(_ body: () -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        defer {
            pasteboard.clearContents()
            pasteboard.writeObjects(saved.map { representations in
                let item = NSPasteboardItem()
                for (type, data) in representations { item.setData(data, forType: type) }
                return item
            })
        }
        body()
    }

    @MainActor
    private struct Fixture {
        let store: DocumentStore
        let sessionID: UUID
        let window: MainWindowController
        let reader: ReaderViewController
        let document: PDFDocument
        let page: PDFPage

        init(permissions: Int? = nil, existingNote: Bool = false, showWindow: Bool = true) throws {
            store = makeIsolatedDocumentStore()
            let url = try TestPDFFixtures.makeSearchablePDF(named: "reader-context-menu", pages: ["alpha beta gamma"])
            if let permissions {
                let source = try XCTUnwrap(PDFDocument(url: url))
                if existingNote {
                    let selection = try XCTUnwrap(source.findString("alpha", withOptions: []).first)
                    let records = HighlightService.applyHighlight(to: selection)
                    _ = HighlightService.updateComment("Existing note", for: records)
                }
                XCTAssertTrue(source.write(to: url, withOptions: [
                    .ownerPasswordOption: "owner-only", .userPasswordOption: "",
                    .accessPermissionsOption: NSNumber(value: permissions),
                ]))
            }
            sessionID = try store.open(documentAt: url).id
            window = MainWindowController(documentStore: store)
            if showWindow { window.showWindow(nil) }
            window.window?.contentView?.layoutSubtreeIfNeeded()
            reader = try XCTUnwrap((window.window?.contentViewController as? SplitViewController)?.readerViewController)
            document = try XCTUnwrap(reader.pdfView.document)
            page = try XCTUnwrap(document.page(at: 0))
            // Center the document before converting page points into mouse events.
            reader.reflowForContainerSizeChange()
        }

        func selection(_ text: String) throws -> PDFSelection {
            try XCTUnwrap(document.findString(text, withOptions: []).first)
        }

        func menu(over selection: PDFSelection) throws -> NSMenu {
            let bounds = selection.bounds(for: page)
            return try menu(at: CGPoint(x: bounds.midX, y: bounds.midY))
        }

        func clickMark(at bounds: NSRect) throws {
            let window = try XCTUnwrap(window.window)
            // Dispatch through AppKit so hitTest sees this click as the current event.
            NSApp.postEvent(try mouse(.leftMouseUp, at: bounds), atStart: true)
            NSApp.postEvent(try mouse(.leftMouseDown, at: bounds), atStart: true)
            let down = try XCTUnwrap(NSApp.nextEvent(matching: .leftMouseDown, until: .now, inMode: .default, dequeue: true))
            XCTAssertTrue(window.contentView?.hitTest(down.locationInWindow) === reader.pdfView)
            NSApp.sendEvent(down)
            XCTAssertNil(reader.annotationInteraction.colorTools)
            let up = try XCTUnwrap(NSApp.nextEvent(matching: .leftMouseUp, until: .now, inMode: .default, dequeue: true))
            NSApp.sendEvent(up)
        }

        func mouse(_ type: NSEvent.EventType, at bounds: NSRect, clicks: Int = 1) throws -> NSEvent {
            let point = CGPoint(x: bounds.midX, y: bounds.midY)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: reader.pdfView.convert(reader.pdfView.convert(point, from: page), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: try XCTUnwrap(window.window).windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        }

        func menu(at point: CGPoint) throws -> NSMenu {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown,
                location: reader.pdfView.convert(reader.pdfView.convert(point, from: page), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: try XCTUnwrap(window.window).windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            return try XCTUnwrap(reader.pdfView.menu(for: event))
        }
    }
}
