import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFPageAssemblyTests: XCTestCase {
    func testMergeOrderAndInternalDestinationsSurviveWriting() throws {
        let source = try linkedPDF()
        let prefixURL = try TestPDFFixtures.makeSearchablePDF(named: "start", pages: ["Cover"])
        let prefix = try PDFPart(document: XCTUnwrap(PDFDocument(url: prefixURL)), title: "Cover")
        let part = try PDFPart(document: source, title: "Chapter")
        let output = try PDFPageAssembly.compose([prefix, part])
        let copy = try roundTrip(output)
        XCTAssertEqual(copy.pageCount, 4)
        XCTAssertTrue(try XCTUnwrap(copy.page(at: 0)?.string).contains("Cover"))
        XCTAssertTrue(try XCTUnwrap(copy.page(at: 1)?.string).contains("First"))
        XCTAssertEqual(copy.page(at: 2)?.rotation, 90)
        try checkLinks(copy, from: 1, to: 3)
        let outline = OutlineExtractor.extract(from: copy)
        XCTAssertEqual(outline.map(\.title), ["Cover", "Chapter"])
        XCTAssertEqual(outline.last?.children.first?.pageIndex, 3)
        try checkLinks(source, from: 0, to: 2)
        XCTAssertEqual(source.pageCount, 3)
        XCTAssertTrue(source.page(at: 0)?.document === source)
    }

    func testExtractDropsOnlyLinksToExcludedPages() throws {
        let source = try linkedPDF()
        let part = try PDFPart(document: source, title: "Excerpt", pages: [0, 1])
        let output = try roundTrip(PDFPageAssembly.compose([part]))
        XCTAssertEqual(output.pageCount, 2)
        let links = try XCTUnwrap(output.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.url, webURL)
        XCTAssertTrue(OutlineExtractor.extract(from: output).isEmpty)
        try checkLinks(source, from: 0, to: 2)
    }

    func testFixedExportKeepsLinksAndSearchableContentOffTheAnnotationLayer() throws {
        let source = try linkedPDF()
        let mark = PDFAnnotation(bounds: .init(x: 50, y: 235, width: 300, height: 42), forType: .freeText,
                                 withProperties: nil)
        mark.font = NSFont(name: "PingFangSC-Regular", size: 16)
        mark.contents = "会议记录 13:30"
        mark.color = .clear
        source.page(at: 0)?.addAnnotation(mark)
        let bytes = try FixedPDFService.data(from: source)
        let flat = try XCTUnwrap(PDFDocument(data: bytes))
        let first = try XCTUnwrap(flat.page(at: 0))
        XCTAssertFalse(first.annotations.contains { $0.type == "FreeText" })
        XCTAssertTrue(try XCTUnwrap(first.string).contains("13:30"))
        XCTAssertTrue(try XCTUnwrap(first.string).contains("First"))
        XCTAssertTrue(source.page(at: 0)?.annotations.contains(mark) == true)
        XCTAssertEqual(flat.page(at: 1)?.rotation, 90)
        try checkLinks(flat, from: 0, to: 2)
        XCTAssertEqual(OutlineExtractor.extract(from: flat).first?.pageIndex, 2)
    }

    func testNestedWebBookmarksSurviveExtractionAndFlattening() throws {
        let source = try linkedPDF()
        let parent = try XCTUnwrap(source.outlineRoot?.child(at: 0))
        let site = PDFOutline()
        site.action = PDFActionURL(url: webURL)
        site.label = "Reference"
        parent.insertChild(site, at: 0)
        let note = PDFAnnotation(bounds: .init(x: 35, y: 150, width: 28, height: 20), forType: .square, withProperties: nil)
        source.page(at: 0)?.addAnnotation(note)
        let excerpt = try roundTrip(PDFPageAssembly.compose([PDFPart(document: source, title: "First", pages: [0])]))
        let fixed = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: source)))
        for result in [excerpt, fixed] {
            let child = try XCTUnwrap(result.outlineRoot?.child(at: 0)?.child(at: 0))
            XCTAssertEqual((child.action as? PDFActionURL)?.url, webURL)
        }
        XCTAssertNil(excerpt.outlineRoot?.child(at: 0)?.destination)
        XCTAssertTrue(fixed.outlineRoot?.child(at: 0)?.destination?.page === fixed.page(at: 2))
    }

    func testFlatteningKeepsEditableFormValuesAndOriginalAnnotationObjects() throws {
        let source = try linkedPDF()
        let page = try XCTUnwrap(source.page(at: 1))
        let field = PDFAnnotation(bounds: CGRect(x: 120, y: 200, width: 150, height: 28), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "review"
        field.widgetStringValue = "Ready"
        page.addAnnotation(field)
        let box = PDFAnnotation(bounds: CGRect(x: 108, y: 192, width: 185, height: 50), forType: .square, withProperties: nil)
        page.addAnnotation(box)
        let result = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: source)))
        let remaining = try XCTUnwrap(result.page(at: 1)).annotations
        XCTAssertEqual(remaining.compactMap(\.type), ["Widget"])
        XCTAssertEqual(remaining.first?.fieldName, "review")
        XCTAssertEqual(remaining.first?.widgetStringValue, "Ready")
        remaining.first?.widgetStringValue = "Changed"
        XCTAssertEqual(field.widgetStringValue, "Ready")
        XCTAssertTrue(page.annotations.contains(box))
    }

    func testRangeValidationAndFailedSelectionDoNotChangeTheDraft() throws {
        var part = try PDFPart(document: linkedPDF(), title: "Source")
        try part.selectPages("1， 3")
        XCTAssertEqual(part.pages, [0, 2])
        XCTAssertEqual(part.rangeLabel, "1, 3")
        for text in ["0", "-1", "1–4", "3–2", "1, ", "1-2-3", "b"] {
            XCTAssertThrowsError(try part.selectPages(text))
            XCTAssertEqual(part.pages, [0, 2])
        }
        try part.selectPages("1–2,2")
        XCTAssertEqual(part.rangeLabel, "1–2")
        try part.selectPages("")
        XCTAssertEqual(part.pages, [0, 1, 2])
        XCTAssertThrowsError(try PDFPageAssembly.compose([]))
    }

    func testUnsavedEditsAreMergedWithoutWritingToTheSource() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "test", pages: ["text"])
        let original = try Data(contentsOf: url)
        let session = try store.open(documentAt: url)
        let document = try store.pdfDocument(for: session.id)
        let note = PDFAnnotation(bounds: CGRect(x: 12, y: 20, width: 80, height: 30), forType: .freeText, withProperties: nil)
        note.contents = "Unsaved"
        document.page(at: 0)?.addAnnotation(note)
        store.setDirty(true, for: session.id)
        let copy = try roundTrip(PDFPageAssembly.compose([store.pdfPart(at: url)]))
        XCTAssertEqual(copy.page(at: 0)?.annotations.first?.contents, "Unsaved")
        XCTAssertTrue(store.session(for: session.id)?.isDirty == true)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertThrowsError(try store.checkPDFOutput(url))
        let alias = url.deletingLastPathComponent().appendingPathComponent("alias.pdf")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: url)
        XCTAssertThrowsError(try store.checkPDFOutput(alias))
    }

    private var webURL: URL { URL(string: "https://example.org/reader")! }

    private func roundTrip(_ document: PDFDocument) throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(data: try PDFPageAssembly.data(for: document)))
    }

    private func linkedPDF() throws -> PDFDocument {
        let url = try TestPDFFixtures.makeSearchablePDF(named: "chapter", pages: ["First", "Second", "Last"])
        let base = try XCTUnwrap(PDFDocument(url: url))
        let doc = PDFDocument()
        for i in 0..<base.pageCount {
            doc.insert(try XCTUnwrap(base.page(at: i)?.copy() as? PDFPage), at: i)
        }
        doc.page(at: 1)?.rotation = 90
        let destination = PDFDestination(page: try XCTUnwrap(doc.page(at: 2)), at: .init(x: 73, y: 301))
        let leaf = PDFOutline()
        leaf.label = "Last"
        leaf.destination = destination
        let root = PDFOutline()
        root.insertChild(leaf, at: 0)
        doc.outlineRoot = root
        let link = PDFAnnotation(bounds: .init(x: 50, y: 400, width: 72, height: 15), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: destination)
        doc.page(at: 0)?.addAnnotation(link)
        let urlLink = PDFAnnotation(bounds: .init(x: 150, y: 400, width: 72, height: 15), forType: .link, withProperties: nil)
        urlLink.url = webURL
        doc.page(at: 0)?.addAnnotation(urlLink)
        return try roundTrip(doc)
    }

    private func checkLinks(_ document: PDFDocument, from: Int, to: Int) throws {
        let links = try XCTUnwrap(document.page(at: from)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.count, 2)
        XCTAssertTrue(links.contains { $0.url == webURL })
        let target = try XCTUnwrap(links.compactMap(PDFPageAssembly.destination).first)
        XCTAssertEqual(target.point, CGPoint(x: 73, y: 301))
        XCTAssertTrue(target.page === document.page(at: to))
    }
}
