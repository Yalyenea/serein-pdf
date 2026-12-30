import PDFKit
import XCTest
@testable import Serein

enum MathFixtures {
    // Textglide a20793e9895d, tests/latex/pdf (MIT, see LICENSE).
    // CM pages 3,71,122,130,147,151,153,161,180,188,191,195,201,204,228,237,251
    // followed by LM 122, Times 188, Unicode 3, mathptmx 161 and KaTeX 147,
    // then pdf-2 CM 140 and mathptmx 53,157.
    static func url(_ name: String = "textglide") -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MathCopy/Fixtures/\(name).pdf")
    }

    static func document(_ name: String = "textglide") throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(url: url(name)))
    }

    static func whole(_ page: PDFPage) throws -> PDFSelection {
        try XCTUnwrap(page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)))
    }

    static func page(_ stream: String, fonts: String = "/F 4 0 R") throws -> PDFDocument {
        let data = TestPDFFixtures.pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /MediaBox [0 0 600 400] /Parent 2 0 R /Resources << /Font << \(fonts) >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream",
        ])
        return try XCTUnwrap(PDFDocument(data: data))
    }

    static func columns(stagger: Int = 0) throws -> PDFDocument {
        var content = "BT /F 16 Tf 1 0 0 1 175 350 Tm (Heading above both columns of text) Tj ET\n"
        for i in 1...8 {
            let y = 320 - i * 16
            let left = i == 5 ? "Left 5 ends here." : "Left \(i) with several words on the left side."
            content += "BT /F 12 Tf 1 0 0 1 45 \(y) Tm (\(left)) Tj ET\n"
            content += "BT /F 12 Tf 1 0 0 1 317 \(y - stagger) Tm (Right \(i) with several words on the right.) Tj ET\n"
        }
        return try page(content)
    }
}
