import AppKit
import PDFKit

/// Produces a separate sharing copy. PDFKit's burn-in removes interactive
/// annotations too, so links and form widgets must stay out of that pass.
enum FixedPDFService {
    static func data(from document: PDFDocument, flattenForm: Bool = false, rewriteText: Bool = false) throws -> Data {
        guard document.canFlattenForSharing else {
            throw PDFToolError.restricted(document.documentURL?.lastPathComponent ?? "PDF")
        }
        let hasForm = document.hasFormFields
        guard !hasForm || flattenForm else { throw PDFToolError.interactiveForm }
        let (sourceData, draft) = try PDFPageAssembly.snapshot(of: document, rewriteText: rewriteText)
        let count = draft.pageCount
        var widgets = [(Int, PDFAnnotation)]()
        var hasMarks = false
        for index in 0..<count {
            guard let page = draft.page(at: index) else { throw PDFToolError.exportFailed }
            let annotations = page.annotations
            PDFMarkupReader.restoreOpacity(on: page, annotations: annotations)
            for mark in annotations {
                switch mark.type {
                case "Link", "Popup":
                    page.removeAnnotation(mark)
                case "Widget" where !hasForm:
                    widgets.append((index, mark))
                    page.removeAnnotation(mark)
                default:
                    if mark.shouldDisplay {
                        mark.shouldPrint = true
                        hasMarks = true
                    } else {
                        page.removeAnnotation(mark)
                    }
                }
            }
        }
        if !hasMarks && !hasForm { return sourceData }
        let options = [PDFDocumentWriteOption.burnInAnnotationsOption: true]
        guard let data = draft.dataRepresentation(options: options),
              let baked = PDFDocument(data: data), baked.pageCount == count else { throw PDFToolError.exportFailed }
        let result = PDFDocument()
        var pages: [Int: PDFPage] = [:]
        for i in 0..<count {
            guard let page = baked.page(at: i)?.copy() as? PDFPage else { throw PDFToolError.exportFailed }
            result.insert(page, at: i)
            pages[i] = page
        }
        for (i, page) in pages {
            guard let source = document.page(at: i) else { throw PDFToolError.exportFailed }
            PDFPageAssembly.copyLinks(from: source, to: page, pages: pages)
        }
        for (i, widget) in widgets {
            guard let copy = widget.copy() as? PDFAnnotation else { throw PDFToolError.exportFailed }
            pages[i]?.addAnnotation(copy)
        }
        let root = PDFOutline()
        PDFOutlineSnapshot.capture(document)?.appendChildren(to: root) { pages[$0] }
        if root.numberOfChildren > 0 { result.outlineRoot = root }
        return try PDFPageAssembly.data(for: result)
    }
}
