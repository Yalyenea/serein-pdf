import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFPageEditTests: XCTestCase {
    private func fixture() throws -> (DocumentStore, UUID, PDFDocument) {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "ordered", pages: ["Apple", "Banana", "Cedar", "Dahlia", "Elm"])
        let id = try store.open(documentAt: url).id
        return (store, id, try store.pdfDocument(for: id))
    }

    private func labels(_ doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).map { doc.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    }

    func testMovingDisjointPagesPreservesWindowAndSplitPositionsAcrossUndo() throws {
        let (store, id, pdf) = try fixture()
        let owner = try XCTUnwrap(store.session(for: id))
        let other = try store.open(documentAt: owner.url, in: store.createWindow())
        store.setSplitEnabled(true, in: store.defaultWindowID)
        store.activate(sessionID: id, in: store.defaultWindowID, targetPane: .secondary)
        let comparison = try XCTUnwrap(store.displayedSessionID(for: .secondary, in: store.defaultWindowID))
        store.updateCurrentPage(index: 1, for: id)
        store.updateCurrentPage(index: 2, for: comparison)
        store.updateCurrentPage(index: 3, for: other.id)
        let selected = try store.editPages(.move([1, 3], before: 5), for: comparison)
        XCTAssertEqual(selected, [3, 4])
        XCTAssertEqual(labels(pdf), ["Apple", "Cedar", "Elm", "Banana", "Dahlia"])
        XCTAssertEqual(store.session(for: id)?.currentPageIndex, 3)
        XCTAssertEqual(store.session(for: comparison)?.currentPageIndex, 1)
        XCTAssertEqual(store.session(for: other.id)?.currentPageIndex, 4)
        XCTAssertTrue(store.session(for: other.id)?.isDirty == true)
        XCTAssertTrue(store.undoLastHighlight(for: other.id))
        XCTAssertEqual(store.session(for: comparison)?.currentPageIndex, 2)
        XCTAssertEqual(labels(pdf), ["Apple", "Banana", "Cedar", "Dahlia", "Elm"])
        XCTAssertTrue(store.redoLastHighlight(for: id))
        try store.saveAnnotations(for: comparison)
        XCTAssertEqual(labels(try XCTUnwrap(PDFDocument(url: owner.url))), labels(pdf))
        XCTAssertFalse(try XCTUnwrap(store.session(for: other.id)).isDirty)
    }

    func testHighlightDeleteRotateAndUndoStayInOneHistory() throws {
        let (store, id, doc) = try fixture()
        let page = try XCTUnwrap(doc.page(at: 2))
        let records = HighlightService.applyHighlight(to: try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 5))))
        store.noteHighlightsAdded(records, for: id)
        XCTAssertEqual(store.annotationGroups(for: id).first?.pageIndex, 2)
        try store.editPages(.rotate([0, 2], clockwise: false), for: id)
        XCTAssertEqual(page.rotation, 270)
        try store.editPages(.delete([1, 2]), for: id)
        XCTAssertEqual(labels(doc), ["Apple", "Dahlia", "Elm"])
        XCTAssertTrue(store.annotationGroups(for: id).isEmpty)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertEqual(store.annotationGroups(for: id).first?.pageIndex, 2)
        XCTAssertTrue(doc.page(at: 2) === page)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertEqual(page.rotation, 0)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertTrue(store.redoLastHighlight(for: id))
        XCTAssertEqual(page.annotations.count, 1)
    }

    private func linkedSource() throws -> (DocumentStore, UUID, PDFDocument, PDFPage) {
        let (store, id, doc) = try fixture()
        let source = try XCTUnwrap(doc.page(at: 0))
        let link = PDFAnnotation(bounds: .init(x: 30, y: 30, width: 20, height: 12), forType: .link, withProperties: nil)
        let dest = PDFDestination(page: try XCTUnwrap(doc.page(at: 2)), at: .init(x: 37, y: 125))
        link.action = PDFActionGoTo(destination: dest)
        source.addAnnotation(link)
        let outline = PDFOutline()
        let entry = PDFOutline()
        entry.label = "Cedar"
        entry.destination = dest
        outline.insertChild(entry, at: 0)
        doc.outlineRoot = outline
        return (store, id, doc, source)
    }

    func testDeletingTargetRemovesInboundLinkAndUndoBringsItBack() throws {
        let (store, id, doc, source) = try linkedSource()
        try store.editPages(.delete([2]), for: id)
        XCTAssertTrue(source.annotations.isEmpty)
        XCTAssertTrue(store.outlineTree(for: id).isEmpty)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(PDFPageAssembly.destination(of: try XCTUnwrap(source.annotations.first))?.page === doc.page(at: 2))
        XCTAssertEqual(store.outlineTree(for: id).first?.pageIndex, 2)
    }

    func testSavedInternalDestinationsSurviveMovingAndRestoringAnExistingPage() throws {
        let (_, _, sourcePDF) = try fixture()
        let pdf = PDFDocument()
        for i in 0..<sourcePDF.pageCount {
            pdf.insert(try XCTUnwrap(sourcePDF.page(at: i)?.copy() as? PDFPage), at: i)
        }
        let target = PDFDestination(page: try XCTUnwrap(pdf.page(at: 2)), at: CGPoint(x: 37, y: 125))
        let link = PDFAnnotation(bounds: CGRect(x: 30, y: 30, width: 20, height: 12), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: target)
        pdf.page(at: 0)?.addAnnotation(link)
        let root = PDFOutline(), node = PDFOutline()
        node.destination = target
        node.label = "Cedar"
        root.insertChild(node, at: 0)
        let website = PDFOutline()
        website.label = "Source"
        let address = try XCTUnwrap(URL(string: "https://example.org/reader"))
        website.action = PDFActionURL(url: address)
        root.insertChild(website, at: 1)
        pdf.outlineRoot = root
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("linked.pdf")
        try PDFPageAssembly.data(for: pdf).write(to: url)
        let store = makeIsolatedDocumentStore()
        let id = try store.open(documentAt: url).id
        func verify(source: Int, target: Int) throws {
            let saved = try XCTUnwrap(PDFDocument(data: try store.editableCopyData(for: id)))
            let link = try XCTUnwrap(saved.page(at: source)?.annotations.first(where: { $0.type == "Link" }))
            let destination = try XCTUnwrap(PDFPageAssembly.destination(of: link))
            XCTAssertTrue(destination.page === saved.page(at: target))
            XCTAssertEqual(destination.point, CGPoint(x: 37, y: 125))
            XCTAssertEqual(OutlineExtractor.extract(from: saved).first?.pageIndex, target)
            XCTAssertEqual((saved.outlineRoot?.child(at: 1)?.action as? PDFActionURL)?.url, address)
        }
        try verify(source: 0, target: 2)
        try store.editPages(.move([2], before: 0), for: id)
        try verify(source: 1, target: 0)
        try store.editPages(.delete([0]), for: id)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        try verify(source: 1, target: 0)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        try verify(source: 0, target: 2)
        try store.editPages(.insertBlank(after: 0), for: id)
        try verify(source: 0, target: 3)
        XCTAssertTrue(store.prepareAutoSaveJobs(now: .distantFuture).jobs.isEmpty)
    }

    func testPageUndoResumesAnnotationSaveOnlyAtTheSavedRevision() throws {
        let (store, id, doc) = try fixture()
        for action in [PDFPageAction.rotate([0], clockwise: true), .insertBlank(after: 1),
                       .move([0], before: 2), .delete([1])] {
            try store.editPages(action, for: id)
            XCTAssertTrue(store.undoLastHighlight(for: id))
            XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
        }
        let page = try XCTUnwrap(doc.page(at: 0))
        let text = PDFMarkup.text("reviewed", at: .init(x: 18, y: 120), on: page, style: .init())
        try store.replaceMarkup(nil, with: text, on: page, for: id)
        try store.editPages(.delete([1]), for: id)
        XCTAssertTrue(store.prepareAutoSaveJobs(now: .distantFuture).jobs.isEmpty)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        let jobs = store.prepareAutoSaveJobs(now: .distantFuture).jobs
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(try XCTUnwrap(PDFDocument(data: XCTUnwrap(jobs.first).data)).pageCount, 5)
        XCTAssertTrue(store.redoLastHighlight(for: id))
        try store.saveAnnotations(for: id)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(try XCTUnwrap(store.session(for: id)).hasPageChanges)
        XCTAssertTrue(store.redoLastHighlight(for: id))
        XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        try store.editPages(.rotate([0], clockwise: true), for: id)
        XCTAssertTrue(try XCTUnwrap(store.session(for: id)).hasPageChanges)
        XCTAssertTrue(store.prepareAutoSaveJobs(now: .distantFuture).jobs.isEmpty)
    }

    func testInsertionsRoundTripBlankSizeAndCopiedText() throws {
        let (store, id, doc) = try fixture()
        let original = try XCTUnwrap(store.session(for: id)).url
        try store.editPages(.rotate([0], clockwise: true), for: id)
        try store.editPages(.insertBlank(after: 0), for: id)
        let blank = try XCTUnwrap(doc.page(at: 1))
        XCTAssertEqual(blank.rotation, 90)
        XCTAssertEqual(blank.bounds(for: .mediaBox), doc.page(at: 0)?.bounds(for: .mediaBox))
        let file = try TestPDFFixtures.makeSearchablePDF(named: "insert", pages: ["Rose", "Lily"])
        let part = try store.pdfPart(at: file)
        try store.editPages(.insert([part], at: 2), for: id)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertEqual(doc.pageCount, 6)
        XCTAssertTrue(store.redoLastHighlight(for: id))
        try store.saveAnnotations(for: id)
        let reopened = try XCTUnwrap(PDFDocument(url: original))
        XCTAssertEqual(labels(reopened), ["Apple", "", "Rose", "Lily", "Banana", "Cedar", "Dahlia", "Elm"])
        XCTAssertEqual(reopened.page(at: 1)?.rotation, 90)
        XCTAssertEqual(labels(part.document), ["Rose", "Lily"])
    }

    func testUndoMoveAfterDeletingAndRestoringTheMovedBlock() throws {
        let (store, id, doc) = try fixture()
        let pages = try (0..<doc.pageCount).map { try XCTUnwrap(doc.page(at: $0)) }
        try store.editPages(.move([2, 3, 4], before: 0), for: id)
        try store.editPages(.delete([0, 1, 2]), for: id)
        for _ in 0..<2 { XCTAssertTrue(store.undoLastHighlight(for: id)) }
        XCTAssertEqual(labels(doc), ["Apple", "Banana", "Cedar", "Dahlia", "Elm"])
        for (index, page) in pages.enumerated() { XCTAssertTrue(doc.page(at: index) === page) }
        for _ in 0..<2 { XCTAssertTrue(store.redoLastHighlight(for: id)) }
        XCTAssertEqual(labels(doc), ["Apple", "Banana"])
    }

    func testRejectedAndNoOpEditsLeaveDocumentClean() throws {
        let (store, id, doc) = try fixture()
        XCTAssertThrowsError(try store.editPages(.delete(IndexSet(integersIn: 0..<5)), for: id))
        XCTAssertThrowsError(try store.editPages(.rotate([5], clockwise: true), for: id))
        XCTAssertThrowsError(try store.editPages(.insertBlank(after: -1), for: id))
        XCTAssertNil(try store.editPages(.move([1, 2], before: 3), for: id))
        XCTAssertEqual(doc.pageCount, 5)
        XCTAssertTrue(store.session(for: id)?.undoStack.isEmpty == true)
        XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
    }

    func testSearchTracksUnwrittenOrderThenDiscardRestoresTheSource() async throws {
        let (store, id, _) = try fixture()
        let wid = store.defaultWindowID
        try store.editPages(.move([0], before: 5), for: id)
        store.updateSearch(query: "Apple", scope: .currentDocument, in: wid)
        for _ in 0..<200 where store.searchSnapshot(in: wid).isSearching {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.searchSnapshot(in: wid).matches(for: id).first?.location, .page(4))
        let source = try XCTUnwrap(store.session(for: id)?.url)
        store.close(sessionID: id)
        XCTAssertNil(store.loadedPDFDocument(for: id))
        let reopened = try store.open(documentAt: source)
        XCTAssertEqual(labels(try store.pdfDocument(for: reopened.id)).first, "Apple")
        XCTAssertFalse(reopened.hasPageChanges)
    }
}
