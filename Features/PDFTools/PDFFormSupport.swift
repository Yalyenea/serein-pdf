import AppKit
import CoreText
import PDFKit

@MainActor
enum PDFFormCopy {
    static var message: String {
        L10n.text("Form entries and visible annotations will become part of the pages. The copy can’t be filled in. The original stays editable.",
                  "填写内容和可见批注将固定到页面上。副本不能继续填写，原件仍可编辑。")
    }

    static func configure(_ panel: NSSavePanel) {
        panel.message = message
        panel.prompt = L10n.text("Flatten and Save", "固定并保存")
    }

    static func confirm() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.text("Flatten the form in this copy?", "将表单固定到副本中？")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.text("Flatten", "固定表单"))
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

extension PDFDocument {
    /// The field tree lives in the catalog, independently of the widgets on
    /// each page. Copying just the widgets breaks radio groups and their values.
    var hasFormFields: Bool {
        guard let catalog = documentRef?.catalog else { return false }
        var form: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form else { return false }
        var fields: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return false }
        return CGPDFArrayGetCount(fields) > 0
    }
}

/// Keep the editable FreeText contents and font. Draw the appearance as
/// outlines so the incremental writer does not generate incomplete font
/// streams. Forcing a page-tree rewrite would orphan existing form fields.
final class PDFFormTextAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let font, let contents, !contents.isEmpty, let page else { return }
        let transform = page.transform(for: .cropBox)
        let rect = bounds.applying(transform).insetBy(dx: 2, dy: 2)
        guard !rect.isEmpty, !rect.isNull else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(transform.inverted())
        context.translateBy(x: rect.minX, y: rect.minY)
        context.setFillColor((fontColor ?? .black).cgColor)
        let text = NSAttributedString(string: contents, attributes: [.font: font])
        let path = CGPath(rect: CGRect(origin: .zero, size: rect.size), transform: nil)
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), path, nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let face = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                if CTFontGetSymbolicTraits(face).contains(.traitColorGlyphs) {
                    context.textPosition = origin
                    CTRunDraw(run, context, CFRange())
                    continue
                }
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var offsets = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &offsets)
                for (glyph, offset) in zip(glyphs, offsets) {
                    var position = CGAffineTransform(translationX: origin.x + offset.x, y: origin.y + offset.y)
                    if let outline = CTFontCreatePathForGlyph(face, glyph, &position) { context.addPath(outline) }
                }
            }
        }
        context.fillPath()
    }
}
