import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class PDFFormTests: XCTestCase {
    private func radioForm() -> Data {
        func appearance(_ drawing: String) -> String {
            let stream = "0 G 1 w 1 1 18 18 re S " + drawing
            return """
            << /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Resources << >> /Length \(stream.utf8.count) >>
            stream
            \(stream)
            endstream
            """
        }
        return TestPDFFixtures.pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << >> /Annots [6 0 R 7 0 R] >>",
            "<< /Fields [5 0 R] /DR << /Font << /Helv 8 0 R >> >> /DA (/Helv 12 Tf 0 g) >>",
            "<< /FT /Btn /Ff 49152 /T (Choice) /V /A /Kids [6 0 R 7 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /Rect [40 120 60 140] /Parent 5 0 R /P 3 0 R " +
                "/AS /A /AP << /N << /Off 9 0 R /A 10 0 R >> >> >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /Rect [40 75 60 95] /Parent 5 0 R /P 3 0 R " +
                "/AS /Off /AP << /N << /Off 9 0 R /B 10 0 R >> >> >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            appearance(""),
            appearance("0.1 0.2 0.6 rg 5 5 10 10 re f"),
        ])
    }

    func testEditableTextPreservesRadioFieldTreeAndFlatteningRequiresAChoice() throws {
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("form.pdf")
        let original = radioForm()
        try original.write(to: url)
        let store = makeIsolatedDocumentStore()
        let id = try store.open(documentAt: url).id
        let doc = try store.pdfDocument(for: id)
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertTrue(doc.hasFormFields)
        let mark = PDFMarkup.text("复核材料 80", at: .init(x: 15, y: 192), on: page, style: .init())
        try store.replaceMarkup(nil, with: mark, on: page, for: id)
        XCTAssertThrowsError(try FixedPDFService.data(from: doc))
        XCTAssertThrowsError(try store.editPages(.insertBlank(after: 0), for: id))
        let fixed = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: doc, flattenForm: true)))
        XCTAssertFalse(fixed.hasFormFields)
        XCTAssertTrue(try XCTUnwrap(fixed.page(at: 0)).annotations.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(page.annotations.count, 3)
        try store.saveAnnotations(for: id)
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue(reopened.hasFormFields)
        let saved = try XCTUnwrap(reopened.page(at: 0))
        XCTAssertEqual(saved.annotations.first { $0.markupTool == .text }?.contents, mark.contents)
        let fields = saved.annotations.filter { $0.type == "Widget" }
        XCTAssertEqual(fields.compactMap(\.fieldName), ["Choice", "Choice"])
        XCTAssertEqual(fields.map(\.buttonWidgetState.rawValue), [1, 0])
        let catalog = try XCTUnwrap(reopened.documentRef?.catalog)
        var form: CGPDFDictionaryRef?, resources: CGPDFDictionaryRef?, parent: CGPDFDictionaryRef?
        var fieldTree: CGPDFArrayRef?, children: CGPDFArrayRef?, widgets: CGPDFArrayRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form))
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(form), "DR", &resources))
        XCTAssertTrue(CGPDFDictionaryGetArray(try XCTUnwrap(form), "Fields", &fieldTree))
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(fieldTree), 0, &parent))
        XCTAssertTrue(CGPDFDictionaryGetArray(try XCTUnwrap(parent), "Kids", &children))
        XCTAssertTrue(CGPDFDictionaryGetArray(try XCTUnwrap(saved.pageRef?.dictionary), "Annots", &widgets))
        for index in 0...1 {
            var child: CGPDFDictionaryRef?, widget: CGPDFDictionaryRef?
            XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(children), index, &child))
            XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(widgets), index, &widget))
            XCTAssertEqual(child, widget)
        }
    }

    func testMergingFormRequiresAnExplicitFlattenedCopyAndLeavesSourceIntact() throws {
        let source = try XCTUnwrap(PDFDocument(data: radioForm()))
        let part = try PDFPart(document: source, title: "Form")
        XCTAssertThrowsError(try PDFPageAssembly.compose([part]))
        let copy = try PDFPageAssembly.compose([part.flatteningForm()])
        XCTAssertFalse(copy.hasFormFields)
        XCTAssertTrue(try XCTUnwrap(copy.page(at: 0)).annotations.isEmpty)
        XCTAssertEqual(source.page(at: 0)?.annotations.count, 2)
    }
}
