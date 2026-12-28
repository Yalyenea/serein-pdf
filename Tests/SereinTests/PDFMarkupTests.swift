import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import Serein

@MainActor
final class PDFMarkupTests: XCTestCase {
    private func fixture() throws -> (DocumentStore, UUID, PDFDocument, PDFPage) {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeSearchablePDF(named: "Draft", pages: ["Project", "Appendix"])
        let id = try store.open(documentAt: url).id
        let doc = try store.pdfDocument(for: id)
        return (store, id, doc, try XCTUnwrap(doc.page(at: 0)))
    }

    func testStandardMarkupRemainsEditableAfterReopeningAndFixedTextIsSearchable() throws {
        let (store, id, doc, page) = try fixture()
        let box = page.bounds(for: .cropBox)
        var style = PDFMarkupStyle()
        style.setSize(19)
        style.color = PDFMarkupStyle.colors[1]
        let text = PDFMarkup.text("复核资料 OK", at: CGPoint(x: 121, y: 465), on: page, style: style)
        try store.replaceMarkup(nil, with: text, on: page, for: id)
        let strokes: [[CGPoint]] = [[.init(x: 5, y: 17), .init(x: 20, y: 9), .init(x: 24, y: 22)],
                                    [.init(x: 15, y: 23), .init(x: 32, y: 15)]]
        let signature = try XCTUnwrap(PDFMarkup.signature(strokes, centeredAt: CGPoint(x: 330, y: 70), on: page, style: style))
        try store.replaceMarkup(nil, with: signature, on: page, for: id)
        for (i, tool) in [PDFMarkupTool.rectangle, .ellipse, .arrow, .ink].enumerated() {
            let points = [CGPoint(x: 32, y: 300 - 54 * i), CGPoint(x: 160, y: 336 - 54 * i)]
            let mark = try XCTUnwrap(PDFMarkup.drawing(tool, points: points, in: box, style: style))
            try store.replaceMarkup(nil, with: mark, on: page, for: id)
        }
        try store.saveAnnotations(for: id)
        let reopened = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(store.session(for: id)).url))
        let marks = try XCTUnwrap(reopened.page(at: 0)).annotations
        XCTAssertEqual(marks.compactMap(\.markupTool), [.text, .signature, .rectangle, .ellipse, .arrow, .ink])
        XCTAssertEqual(marks.first?.contents, "复核资料 OK")
        XCTAssertEqual(marks.first?.font?.pointSize, 19)
        XCTAssertEqual(marks.first?.font?.fontName, style.font.fontName)
        XCTAssertEqual(try XCTUnwrap(marks.first?.fontColor?.usingColorSpace(.sRGB)).blueComponent, 0.68, accuracy: 0.01)
        XCTAssertEqual(marks[1].paths?.count, 2)
        XCTAssertEqual(marks[4].endLineStyle, .closedArrow)
        XCTAssertTrue(marks.allSatisfy { $0.shouldPrint })
        style.color = PDFMarkupStyle.colors[4]
        style.lineWidth = 3
        for mark in marks {
            let replacement = try XCTUnwrap(PDFMarkup.restyled(mark, bounds: mark.bounds, style: style))
            XCTAssertEqual(replacement.markupTool, mark.markupTool)
            if mark.markupTool != .text { XCTAssertEqual(replacement.border?.lineWidth, 3) }
        }
        let copy = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: doc)))
        XCTAssertTrue(copy.page(at: 0)?.annotations.isEmpty == true)
        XCTAssertTrue(copy.string?.contains("复核资料") == true)
        XCTAssertTrue(copy.string?.contains("Project") == true)
        XCTAssertEqual(page.annotations.count, marks.count)
    }

    func testLongTextFitsThePageInBothEditableAndFlattenedCopies() throws {
        let url = try TestPDFFixtures.makeBlankPDF(named: "rows", pageSize: .init(width: 690, height: 465))
        for (count, useLatinFont) in [(6, false), (30, false), (30, true)] {
            let document = try XCTUnwrap(PDFDocument(url: url))
            let page = try XCTUnwrap(document.page(at: 0))
            let lines = (1...count).map { String(format: "Row-%02d", $0) }
            let text = lines.map { useLatinFont ? "记录 \($0)  复核" : $0 }.joined(separator: "\n")
            var style = PDFMarkupStyle()
            if useLatinFont { style.font = try XCTUnwrap(NSFont(name: "Helvetica", size: 16)) }
            let note = PDFMarkup.text(text, at: .init(x: 400, y: 430), on: page, style: style)
            page.addAnnotation(note)
            XCTAssertTrue(page.bounds(for: .cropBox).contains(note.bounds))
            if count == 6 { XCTAssertEqual(note.font?.pointSize, 16) }
            let editable = try XCTUnwrap(PDFDocument(data: PDFPageAssembly.data(for: document, rewriteText: true)))
            XCTAssertEqual(editable.page(at: 0)?.annotations.first?.contents, text)
            let fixed = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: document)))
            let visible = try XCTUnwrap(fixed.page(at: 0)?.string).filter { !$0.isWhitespace }
            for line in lines { XCTAssertTrue(visible.contains(line), line) }
        }
    }

    func testAddedContentUsesVisibleAxesAndCropOffsetAfterRotation() throws {
        let (store, id, doc, page) = try fixture()
        page.setBounds(CGRect(x: 15, y: 35, width: 540, height: 650), for: .cropBox)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 90, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let strokes: [[CGPoint]] = [[.zero, CGPoint(x: 135, y: 25)]]
        for angle in [90, 180, 270, 0] {
            page.rotation = angle
            let display = page.transform(for: .cropBox)
            let origin = CGPoint(x: 40, y: 320).applying(display.inverted())
            let text = PDFMarkup.text("复核记录 12345", at: origin, on: page, style: PDFMarkupStyle())
            let stamp = PDFMarkup.image(image, centeredAt: origin, on: page)
            let sign = try XCTUnwrap(PDFMarkup.signature(strokes, centeredAt: origin, on: page, style: PDFMarkupStyle()))
            XCTAssertEqual(page.textAnchor(for: text.bounds), origin)
            for mark in [text, stamp, sign] {
                let visible = mark.bounds.applying(display)
                XCTAssertGreaterThan(visible.width, visible.height)
                XCTAssertTrue(page.displayedCropBox.contains(visible))
            }
            try store.replaceMarkup(nil, with: text, on: page, for: id)
            let flat = try XCTUnwrap(PDFDocument(data: FixedPDFService.data(from: doc)))
            XCTAssertEqual(flat.page(at: 0)?.rotation, angle)
            XCTAssertTrue(flat.string?.contains("12345") == true)
            XCTAssertTrue(store.undoLastHighlight(for: id))
        }
    }

    func testImportedImagesKeepOrientationAndPixelsWithoutTheSourceFile() throws {
        let root = try TestPDFFixtures.makeRootDirectory()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for (width, height, orientation, expectedWidth, expectedHeight) in [
            (80, 48, 1, 80, 48), (80, 48, 6, 48, 80), (8192, 64, 1, 4096, 32)
        ] {
            let url = root.appendingPathComponent("stamp-\(width)-\(orientation).jpg")
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(file))
            let stamp = try PDFMarkup.readImage(at: url)
            try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("moved"))
            XCTAssertEqual(stamp.width, expectedWidth)
            XCTAssertEqual(stamp.height, expectedHeight)
            let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            pixel.draw(stamp, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let bytes = try XCTUnwrap(pixel.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(bytes[0], 230)
            XCTAssertLessThan(bytes[1], 20)
        }
    }

    func testReopenedStampKeepsAppearanceAndPositionAcrossUndoRedo() throws {
        let (store, id, doc, page) = try fixture()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 90, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 90, height: 60))
        let mark = PDFMarkup.image(try XCTUnwrap(ctx.makeImage()), centeredAt: .zero, on: page)
        try store.replaceMarkup(nil, with: mark, on: page, for: id)
        let other = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("image.pdf")
        try PDFPageAssembly.data(for: doc).write(to: url)
        let session = try other.open(documentAt: url)
        let newPage = try XCTUnwrap(try other.pdfDocument(for: session.id).page(at: 0))
        let stamp = try XCTUnwrap(newPage.annotations.first)
        XCTAssertEqual(stamp.markupTool, .image)
        XCTAssertTrue(stamp.hasAppearanceStream)
        let bounds = CGRect(x: 200, y: 125, width: 180, height: 120)
        try other.moveMarkup(stamp, to: bounds, on: newPage, for: session.id)
        XCTAssertTrue(other.undoLastHighlight(for: session.id))
        XCTAssertEqual(stamp.bounds, mark.bounds)
        XCTAssertTrue(other.redoLastHighlight(for: session.id))
        try other.saveAnnotations(for: session.id)
        let second = try XCTUnwrap(PDFDocument(url: url))
        let saved = try XCTUnwrap(second.page(at: 0)?.annotations.first)
        XCTAssertTrue(saved.hasAppearanceStream)
        XCTAssertEqual(saved.bounds, bounds)
        XCTAssertEqual(saved.markupTool, .image)
    }

    func testRestrictedFilesDeclineMarkupAssemblyAndCopiesWithoutDirtyingTheSource() throws {
        let (_, _, pdf, _) = try fixture()
        let data = try XCTUnwrap(pdf.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "fixture-owner",
            PDFDocumentWriteOption.userPasswordOption: "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 0),
        ]))
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("restricted.pdf")
        try data.write(to: url)
        let store = makeIsolatedDocumentStore()
        let id = try store.open(documentAt: url).id
        let document = try store.pdfDocument(for: id)
        let page = try XCTUnwrap(document.page(at: 0))
        let text = PDFMarkup.text("Hello", at: .zero, on: page, style: PDFMarkupStyle())
        XCTAssertThrowsError(try store.replaceMarkup(nil, with: text, on: page, for: id))
        XCTAssertThrowsError(try store.editPages(.delete([0]), for: id))
        XCTAssertThrowsError(try store.pdfPart(at: url))
        XCTAssertThrowsError(try FixedPDFService.data(from: document))
        XCTAssertThrowsError(try store.cleanCopyData(for: id))
        XCTAssertFalse(try XCTUnwrap(store.session(for: id)).isDirty)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testOneHistoryAcrossTextChangesAndPageDeletionRejectsStaleObjects() throws {
        let (store, id, _, page) = try fixture()
        let a = PDFMarkup.text("One", at: .zero, on: page, style: PDFMarkupStyle())
        let b = PDFMarkup.text("Two", at: .zero, on: page, style: PDFMarkupStyle())
        try store.replaceMarkup(nil, with: a, on: page, for: id)
        try store.replaceMarkup(a, with: b, on: page, for: id)
        XCTAssertThrowsError(try store.replaceMarkup(a, with: nil, on: page, for: id))
        try store.editPages(.delete([0]), for: id)
        XCTAssertThrowsError(try store.moveMarkup(b, to: b.bounds.offsetBy(dx: 10, dy: 0), on: page, for: id))
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(page.annotations.first === a)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertTrue(store.redoLastHighlight(for: id))
        XCTAssertTrue(store.redoLastHighlight(for: id))
        XCTAssertTrue(page.annotations.first === b)
    }
}
