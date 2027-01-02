import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class HighlightPaletteTests: XCTestCase {
    func testConfigurationRoundTripsSixColorsAndRejectsUnusableSlots() throws {
        let parser = AppConfigurationParser()
        let old = try parser.parse("[annotations]\nauto_save = \"never\"")
        XCTAssertEqual(old.annotations.highlights.current, .pink)
        XCTAssertEqual(old.annotations.highlights.colors, HighlightColor.presets)
        let config = try parser.parse("""
        [annotations]
        highlight_colors = ["#EF6888", "yellow", "#12AB98", "blue", "purple", "#ffa064"] # custom
        highlight_color = 3
        """)
        XCTAssertEqual(config.annotations.highlights.current.rawValue, "#12ab98")
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("config.toml")
        let store = try AppConfigurationStore(fileURL: url)
        try store.save(config)
        XCTAssertEqual(try AppConfigurationStore(fileURL: url).load(), config)
        for invalid in ["highlight_color = 0", "highlight_color = 7", "highlight_colors = []",
                        "highlight_colors = [\"red\", \"yellow\", \"green\", \"blue\", \"purple\", \"#a0f\"]"] {
            XCTAssertThrowsError(try parser.parse("[annotations]\n" + invalid))
        }
    }

    func testSettingsAndNumberKeysShareTheLastColorWithoutChangingAnExistingPDF() throws {
        let app = NSApplication.shared
        let menu = app.mainMenu, windows = app.windowsMenu
        let source = try TestPDFFixtures.makeSearchablePDF(named: "palette", pages: ["One two"])
        let store = makeIsolatedDocumentStore()
        let id = try store.open(documentAt: source).id
        let secondary = store.createWindow()
        _ = try store.open(documentAt: source, in: secondary)
        let main = MainWindowController(documentStore: store)
        let other = MainWindowController(documentStore: store, windowID: secondary)
        let delegate = AppDelegate()
        let config = try AppConfigurationStore(fileURL: source.deletingLastPathComponent().appendingPathComponent("config.toml"))
        delegate.installMenuForTesting(documentStore: store, controllers: [main, other], configStore: config)
        let settings = SettingsWindowController(configuration: store.appConfiguration, documentStore: store) { [weak delegate] in
            _ = delegate?.applyUpdatedConfiguration($0)
        }
        delegate.settingsWindowController = settings
        defer {
            NotificationCenter.default.removeObserver(delegate)
            settings.close()
            other.close()
            main.close()
            app.mainMenu = menu
            app.windowsMenu = windows
        }
        let root = try XCTUnwrap(settings.window?.contentView)
        let swatch = try XCTUnwrap(findView(identifier: "highlightSwatch4", in: root) as? NSButton)
        XCTAssertTrue(swatch.sendAction(try XCTUnwrap(swatch.action), to: swatch.target))
        let field = try XCTUnwrap(findView(identifier: "highlightColorHex", in: root) as? NSTextField)
        let restore = try XCTUnwrap(findView(identifier: "resetHighlightColors", in: root) as? NSButton)
        let colors = try XCTUnwrap(restore.target as? SettingsHighlightColors)
        XCTAssertTrue(field.sendAction(try XCTUnwrap(field.action), to: field.target))
        XCTAssertFalse(restore.isEnabled)
        XCTAssertEqual(try config.load().annotations.highlights.current, .blue)
        field.stringValue = "#318DBF"
        XCTAssertTrue(field.sendAction(try XCTUnwrap(field.action), to: field.target))
        for controller in [main, other] {
            let split = try XCTUnwrap(controller.window?.contentViewController as? SplitViewController)
            XCTAssertEqual(split.readerViewController.currentHighlightColor.rawValue, "#318dbf")
        }
        let session = try XCTUnwrap(store.session(for: id))
        XCTAssertFalse(session.isDirty)
        XCTAssertFalse(store.hasUndoableHighlight(for: id))
        XCTAssertEqual(try config.load().annotations.highlights.current.rawValue, "#318dbf")
        let keys = ReaderShortcutsController(shortcutsProvider: { [:] }, handlerProvider: { delegate.shortcutHandlerMap() },
                                             isAnnotationModeEnabledProvider: { _ in true })
        let window = try XCTUnwrap(main.window)
        for slot in 1...6 {
            XCTAssertTrue(keys.handleShortcutEvent(for: makeKeyEvent(characters: "\(slot)"), in: window))
            XCTAssertEqual(try config.load().annotations.highlights.selectedIndex, slot - 1)
        }
        let restarted = makeIsolatedDocumentStore(appConfiguration: try config.load())
        XCTAssertEqual(restarted.appConfiguration.annotations.highlights.colors[3].rawValue, "#318dbf")
        XCTAssertEqual(restarted.appConfiguration.annotations.highlights.current, .orange)
        let well = try XCTUnwrap(findView(identifier: "highlightColorWell", in: root) as? NSColorWell)
        well.color = try XCTUnwrap(HighlightColor(rawValue: "#318dbf")).nsColor
        XCTAssertTrue(well.sendAction(try XCTUnwrap(well.action), to: well.target))
        let duplicate = try config.load().annotations.highlights
        XCTAssertEqual(duplicate.index(of: duplicate.colors[3]), 5)
        colors.resetCurrent()
        XCTAssertEqual(try config.load().annotations.highlights.current, .orange)
        XCTAssertTrue(restore.isEnabled)
        colors.resetAll()
        XCTAssertFalse(restore.isEnabled)
        XCTAssertEqual(try config.load().annotations.highlights.colors, HighlightColor.presets)
        XCTAssertEqual(try config.load().annotations.highlights.selectedIndex, 5)
    }

    func testThemeSwitchUpdatesAnUnchangedFieldAndKeepsAnActiveHexDraft() throws {
        let previous = ThemeManager.shared.selection
        defer {
            ThemeManager.shared.apply(light: previous.light, dark: previous.dark,
                lightBackground: previous.lightBackground, darkBackground: previous.darkBackground)
        }
        ThemeManager.shared.apply(light: .rosePineDawn, dark: .rosePineMoon)
        let settings = SettingsWindowController(configuration: .default) { _ in XCTFail("Appearance is not a palette edit") }
        defer { settings.close() }
        let window = try XCTUnwrap(settings.window)
        window.appearance = NSAppearance(named: .aqua)
        settings.refreshChromeColors()
        let field = try XCTUnwrap(findView(identifier: "highlightColorHex", in: window.contentView!) as? NSTextField)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        let light = editor.string
        window.appearance = NSAppearance(named: .darkAqua)
        settings.refreshChromeColors()
        XCTAssertTrue(field.currentEditor() === editor)
        let dark = try XCTUnwrap(ThemeHexColor(color: HighlightColor.pink.nsColor(in: .rosePineMoon)))
        XCTAssertNotEqual(editor.string, light)
        XCTAssertEqual(editor.string, dark.hexString.uppercased())
        editor.string = "#329"
        window.appearance = NSAppearance(named: .aqua)
        settings.refreshChromeColors()
        XCTAssertEqual(editor.string, "#329")
        editor.string = light
    }

    func testExternalOpacityWithReversedRectangleIsReadBeforeEditing() throws {
        let data = TestPDFFixtures.pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 240] /Annots [4 0 R 5 0 R] >>",
            "<< /Type /Annot /Subtype /Link /Rect [15 10 30 40] /A << /S /URI /URI (https://example.org) >> >>",
            "<< /Type /Annot /Subtype /Highlight /Rect [100 72 20 50] /CA 0.31 /C [1 0.7 0.5] /QuadPoints [20 72 100 72 20 50 100 50] >>",
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        HighlightService.prepareAnnotations(in: doc)
        let mark = try XCTUnwrap(doc.page(at: 0)?.annotations.first { $0.type == "Highlight" })
        XCTAssertEqual(mark.color.alphaComponent, 0.31, accuracy: 0.001)
    }

    func testLoadingAndUndoPreserveExistingOpacityAndExternalIdentity() throws {
        let source = try TestPDFFixtures.makeSearchablePDF(named: "existing", pages: ["First second"])
        let original = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(original.page(at: 0))
        let groupID = UUID().uuidString
        for (word, opacity) in [("First", 0.70), ("second", 0.32)] {
            let selection = try XCTUnwrap(original.findString(word, withOptions: []).first)
            let mark = PDFAnnotation(bounds: selection.bounds(for: page), forType: .highlight, withProperties: nil)
            mark.color = NSColor(srgbRed: 0.34, green: 0.66, blue: 0.5, alpha: opacity)
            mark.userName = word == "First" ? groupID : "External author"
            if word == "second" { mark.setValue("review-9", forAnnotationKey: .name) }
            mark.contents = word
            page.addAnnotation(mark)
        }
        let url = source.deletingLastPathComponent().appendingPathComponent("marked.pdf")
        XCTAssertTrue(original.write(to: url))
        let store = makeIsolatedDocumentStore()
        let id = try store.open(documentAt: url).id
        let groups = store.annotationGroups(for: id)
        let first = try XCTUnwrap(groups.first { $0.groupID == groupID }?.records.first?.annotation)
        let second = try XCTUnwrap(groups.first { $0.groupID == "external:review-9" }?.records.first?.annotation)
        XCTAssertEqual(first.color.alphaComponent, 0.70, accuracy: 0.001)
        XCTAssertEqual(second.color.alphaComponent, 0.32, accuracy: 0.001)
        XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
        let bounds = second.bounds
        XCTAssertTrue(store.updateHighlightColor(.blue, forHighlightGroup: "external:review-9", in: id))
        XCTAssertEqual(second.color.alphaComponent, HighlightColor.opacity, accuracy: 0.001)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertEqual(second.color.alphaComponent, 0.32, accuracy: 0.001)
        XCTAssertEqual(second.userName, "External author")
        XCTAssertEqual(second.contents, "second")
        XCTAssertEqual(second.bounds, bounds)
    }

    func testNearbyColorsKeepExactRGBThroughGroupUndoAndReopen() throws {
        let store = makeIsolatedDocumentStore()
        let source = try TestPDFFixtures.makeSearchablePDF(named: "color", pages: ["One two three", "Four five"])
        let session = try store.open(documentAt: source)
        let document = try store.pdfDocument(for: session.id)
        let original = try XCTUnwrap(HighlightColor(rawValue: "#4bb5d0"))
        let next = try XCTUnwrap(HighlightColor(rawValue: "#4bb5d1"))
        let records = try ["One", "Four"].flatMap { word in
            let selection = try XCTUnwrap(document.findString(word, withOptions: []).first)
            return HighlightService.applyHighlight(to: selection, color: original.nsColor)
        }
        XCTAssertEqual(records.count, 2)
        let group = try XCTUnwrap(records.first?.annotation.userName)
        for record in records { record.annotation.userName = group }
        store.noteHighlightsAdded(records, for: session.id)
        XCTAssertTrue(store.updateComment("Keep this note", forHighlightGroup: group, in: session.id))
        XCTAssertTrue(store.updateHighlightColor(next, forHighlightGroup: group, in: session.id))
        XCTAssertFalse(store.updateHighlightColor(next, forHighlightGroup: group, in: session.id))
        XCTAssertTrue(store.undoLastHighlight(for: session.id))
        XCTAssertEqual(records.map { HighlightColor(pdfColor: $0.annotation.color) }, [original, original])
        XCTAssertTrue(store.redoLastHighlight(for: session.id))
        XCTAssertEqual(store.annotationGroups(for: session.id).first?.comment, "Keep this note")
        try store.saveAnnotations(for: session.id)
        let fresh = makeIsolatedDocumentStore()
        let reopened = try fresh.open(documentAt: source)
        let saved = try XCTUnwrap(fresh.annotationGroups(for: reopened.id).first)
        XCTAssertEqual(saved.color, next)
        XCTAssertEqual(saved.comment, "Keep this note")
        XCTAssertEqual(saved.records.count, 2)
        for record in saved.records {
            XCTAssertEqual(HighlightColor(pdfColor: record.annotation.color), next)
            XCTAssertEqual(record.annotation.color.alphaComponent, next.nsColor.alphaComponent, accuracy: 0.01)
        }
        XCTAssertTrue(fresh.updateHighlightColor(.purple, forHighlightGroup: saved.groupID, in: reopened.id))
        XCTAssertTrue(fresh.undoLastHighlight(for: reopened.id))
        XCTAssertEqual(fresh.annotationGroups(for: reopened.id).first?.color, next)
    }
}
