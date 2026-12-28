import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFMergeControllerTests: XCTestCase {
    func testRestrictedCurrentTabDoesNotBlockTheEmptySheetOrBypassExplicitSelection() throws {
        let store = makeIsolatedDocumentStore()
        let source = try TestPDFFixtures.makeSearchablePDF(named: "available", pages: ["Available"])
        let document = try XCTUnwrap(PDFDocument(url: source))
        let restricted = try XCTUnwrap(document.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "fixture-owner",
            PDFDocumentWriteOption.userPasswordOption: "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 0),
        ]))
        let url = source.deletingLastPathComponent().appendingPathComponent("restricted.pdf")
        try restricted.write(to: url)
        let id = store.defaultWindowID
        let locked = try store.open(documentAt: url)
        let sheet = try PDFMergeController(store: store, windowID: id)
        sheet.loadViewIfNeeded()
        XCTAssertTrue(sheet.entries.isEmpty)
        try sheet.add([source], at: 0)
        XCTAssertThrowsError(try sheet.add([url], at: 1))
        XCTAssertEqual(sheet.entries.count, 1)
        let allowed = try store.open(documentAt: source)
        store.selectSessions([allowed.id, locked.id], in: id)
        XCTAssertThrowsError(try PDFMergeController(store: store, windowID: id))
    }

    func testBothTabLayoutsMergeInWindowOrderAndSkipBlankTabs() throws {
        _ = NSApplication.shared
        for mode in TabPresentationMode.allCases {
            let store = makeIsolatedDocumentStore()
            let id = store.defaultWindowID
            let one = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "cover", pages: ["Cover"]))
            _ = store.newBlankTab()
            let two = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "body", pages: ["Body 1", "Body 2"]))
            let three = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "end", pages: ["End"]))
            store.setTabPresentationMode(mode)
            let controller = MainWindowController(documentStore: store)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            window.alphaValue = 0
            window.orderBack(nil)
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            let coordinator = TabListCoordinator(owner: split, documentStore: store, windowID: id)
            coordinator.handleSessionSelection(one.id, modifierFlags: [])
            coordinator.handleSessionSelection(three.id, modifierFlags: .command)
            XCTAssertEqual(store.selectedPDFSessionIDs(in: id), [one.id, three.id])
            coordinator.handleSessionSelection(two.id, modifierFlags: [.command, .shift])
            XCTAssertEqual(store.selectedPDFSessionIDs(in: id), [one.id, two.id, three.id])
            coordinator.handleSessionSelection(one.id, modifierFlags: .shift)
            XCTAssertEqual(store.selectedSessionIDs(in: id).count, 4)
            XCTAssertEqual(store.activeSessionID, one.id)
            window.layoutIfNeeded()
            let item = try XCTUnwrap((mode == .verticalSidebar
                ? split.verticalTabsViewController.tabItemView(for: two.id)
                : split.titlebarTabsController.tabItemView(for: two.id)) as? DocumentTabItemView)
            XCTAssertTrue(item.showsSelectionMark)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let menu = try XCTUnwrap(item.menu(for: event))
            let merge = try XCTUnwrap(menu.items.first { $0.identifier?.rawValue == "mergeSelectedPDFs" })
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(merge.action), to: merge.target, from: merge))
            let sheet = try XCTUnwrap(window.attachedSheet)
            let editor = try XCTUnwrap(sheet.contentViewController as? PDFMergeController)
            XCTAssertLessThanOrEqual(sheet.frame.height, 420)
            XCTAssertEqual(editor.entries.map(\.part.url), [one.url, two.url, three.url])
            XCTAssertEqual(store.activeSessionID, one.id)
            editor.cancelOperation(nil)
        }
    }

    func testPreviewReorderRangeEditAndSaveWithoutTouchingInputs() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let a = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "a", pages: ["Alpha"]))
        let b = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(named: "b", pages: ["Beta", "Gamma"]))
        let original = try Data(contentsOf: b.url)
        store.selectSessions([b.id, a.id], in: store.defaultWindowID)
        let editor = try PDFMergeController(store: store, windowID: store.defaultWindowID)
        let panel = NSWindow(contentViewController: editor)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.layoutIfNeeded()
        editor.move(from: 1, before: 0)
        let range = try XCTUnwrap(findView(identifier: "mergePageRange", in: editor.view) as? NSTextField)
        let submit = try XCTUnwrap(findView(identifier: "mergeAndSave", in: editor.view) as? NSButton)
        let preview = try XCTUnwrap(findView(identifier: "mergePreview", in: editor.view) as? NSImageView)
        let deadline = Date().addingTimeInterval(1)
        while preview.image == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNotNil(preview.image)
        XCTAssertTrue(editor.view.bounds.contains(range.convert(range.bounds, to: editor.view)))
        let destination = a.url.deletingLastPathComponent().appendingPathComponent("result.pdf")
        range.stringValue = "3"
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: range))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertThrowsError(try editor.write(to: destination))
        range.stringValue = "2"
        editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: range))
        XCTAssertTrue(submit.isEnabled)
        XCTAssertThrowsError(try editor.write(to: b.url))
        try editor.write(to: destination)
        let doc = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertTrue(doc.page(at: 0)?.string?.contains("Gamma") == true)
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("Alpha") == true)
        XCTAssertEqual(try Data(contentsOf: b.url), original)
        editor.removeSelection()
        XCTAssertFalse(submit.isEnabled)
        try editor.add([b.url], at: 1)
        XCTAssertTrue(submit.isEnabled)
    }
}
