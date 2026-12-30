import PDFKit

/// Keep native ranges for PDFKit and precise glyph membership for the two ends
/// of a drag. A missing operator and a real neighboring letter can share the
/// same PDFKit insertion point. Never borrow that letter to anchor a formula.
final class MathPDFSelection: PDFSelection {
    private struct Region {
        let page: PDFPage
        let rects: [CGRect]
        var ids: IndexSet?
        var correctedText: String?
        var wholePage: PDFSelection?
    }

    private var regions = [Region]()

    var hasNativeRanges: Bool { !super.pages.isEmpty }
    var hasCorrectedText: Bool { regions.contains(where: { $0.correctedText != nil }) }

    override func copy(with zone: NSZone? = nil) -> Any {
        guard let document = pages.first?.document else { return super.copy(with: zone) }
        let copy = MathPDFSelection(document: document)
        if hasNativeRanges { copy.add(self) }
        copy.regions = regions
        copy.color = color
        return copy
    }

    // An entire formula can be absent from page.string. In that case its
    // geometry, original glyphs and annotation are still useful, with zero
    // PDFKit text ranges. The reader appends pages in document order.
    override var pages: [PDFPage] { regions.isEmpty ? super.pages : regions.map(\.page) }

    override var string: String? {
        guard hasCorrectedText else { return super.string }
        return regions.compactMap { region in
            if let text = region.correctedText { return text }
            guard let source = region.page.string as NSString? else { return nil }
            return (0..<numberOfTextRanges(on: region.page)).compactMap { i -> String? in
                let range = range(at: i, on: region.page)
                guard let indices = Range(range), indices.upperBound <= source.length else { return nil }
                return source.substring(with: range)
            }.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    override var attributedString: NSAttributedString? {
        guard hasCorrectedText else { return super.attributedString }
        return string.map { NSAttributedString(string: $0) }
    }

    override func bounds(for page: PDFPage) -> CGRect {
        guard let region = regions.first(where: { $0.page === page }) else { return super.bounds(for: page) }
        return region.rects.reduce(CGRect.null) { $0.union($1) }
    }

    func rects(on page: PDFPage) -> [CGRect] {
        regions.first { $0.page === page }?.rects ?? []
    }

    func glyphs(on page: PDFPage) -> IndexSet? {
        regions.first { $0.page === page }?.ids
    }

    @MainActor
    func append(_ slice: MathPage.Slice, of parsed: MathSelectionPage, on page: PDFPage) -> Bool {
        guard !slice.rects.isEmpty, !slice.ids.isEmpty else { return false }
        let index = parsed.index
        let offsets = index.offsets(for: slice.ids)
        var region = Region(page: page, rects: slice.rects, ids: slice.ids)
        if offsets.isEmpty {
            guard parsed.layout.lines.contains(where: { line in
                line.runs.contains { $0.tex != nil && $0.ids.contains(where: slice.ids.contains) }
            }) else { return false }
            region.correctedText = slice.ids.map { parsed.layout.letters[$0].text }.joined()
        } else {
            guard let part = index.selection(at: offsets, on: page) else { return false }
            if MathTextIndex.offsets(of: part, on: page).intersection(index.content) != offsets.intersection(index.content) {
                region.correctedText = index.original(offsets)
            }
            add(part)
        }
        regions.append(region)
        color = .clear
        return true
    }

    /// A long drag usually changes only one endpoint. Reuse the intervening
    /// PDFKit selections for the life of that selection and normalize once.
    func appendPages(_ indices: Range<Int>, in document: PDFDocument, reusing previous: MathPDFSelection?) {
        guard !indices.isEmpty else { return }
        var available = [ObjectIdentifier: Region]()
        for region in previous?.regions ?? [] where region.wholePage != nil {
            available[ObjectIdentifier(region.page)] = region
        }
        var middle = [Region]()
        for i in indices {
            guard let page = document.page(at: i) else { continue }
            if let saved = available[ObjectIdentifier(page)] { middle.append(saved); continue }
            guard page.numberOfCharacters > 0,
                  let part = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else { continue }
            var rects = part.selectionsByLine().map { $0.bounds(for: page) }.filter { !$0.isEmpty }
            MathPage.trimOverlaps(&rects)
            middle.append(Region(page: page, rects: rects, wholePage: part))
        }
        if !middle.isEmpty { add(middle.compactMap(\.wholePage)); regions += middle }
    }
}
