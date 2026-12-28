import PDFKit

struct HighlightAnnotationRecord {
    let pageIndex: Int
    let annotation: PDFAnnotation
}

enum DocumentEdit {
    case added([HighlightAnnotationRecord])
    case removed([HighlightAnnotationRecord])
    case recolor([HighlightAnnotationRecord], before: [NSColor], after: NSColor)
    case markup(page: PDFPage, before: PDFAnnotation?, after: PDFAnnotation?)
    case moveMarkup(PDFAnnotation, before: CGRect, after: CGRect)
    case pages(PDFPageEdit)
}
