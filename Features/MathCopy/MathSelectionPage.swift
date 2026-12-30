import Foundation

struct MathSelectionPage: Sendable {
    let layout: MathPage
    let index: MathTextIndex

    init(_ drawing: MathDrawing, text: MathPageText) throws {
        try Task.checkCancellation()
        let layout = try MathPage(drawing)
        try Task.checkCancellation()
        self.init(layout: layout, text: text)
    }

    init(layout: MathPage, text: MathPageText) {
        self.layout = layout
        index = MathTextIndex(text, layout: layout)
    }

    func copy(_ offsets: IndexSet, glyphs: IndexSet? = nil) -> MathCopyResult {
        if let glyphs, let last = glyphs.last, last < layout.letters.count {
            return layout.copy(selected: glyphs) { ids in
                index.original(index.offsets(for: ids))
            }
        }
        // Keep rotated captions, OCR-only text and unsupported font runs in
        // their PDFKit reading order between the independently parsed spans.
        let extra = index.unmatched.intersection(offsets)
        if !layout.complete && !extra.isEmpty {
            let gaps = index.includingWhitespace(extra).rangeView
            guard gaps.count <= 32 else {
                return MathCopyResult(text: index.original(offsets) ?? "", preserved: 1)
            }
            var result = MathCopyResult()
            var start = offsets.first ?? 0
            for gap in gaps {
                if start < gap.lowerBound {
                    let prefix = offsets.intersection(IndexSet(integersIn: start..<gap.lowerBound))
                    result.append(copyText(prefix))
                }
                if let raw = index.original(offsets.intersection(IndexSet(integersIn: gap))) {
                    result.append(MathCopyResult(text: raw))
                }
                start = gap.upperBound
            }
            if let last = offsets.last, start <= last {
                result.append(copyText(offsets.intersection(IndexSet(integersIn: start...last))))
            }
            if result.recognized == 0 { result.text = index.original(offsets) ?? result.text }
            return result
        }
        return copyText(offsets)
    }

    private func copyText(_ offsets: IndexSet) -> MathCopyResult {
        let whole = index.content.isSubset(of: offsets)
        let selected = whole ? nil : index.selectedIDs(offsets)
        var result = layout.copy(selected: selected, unavailable: index.unavailable) { ids in
            index.original(index.offsets(for: ids).intersection(offsets))
        }
        if result.recognized == 0 {
            // Some fonts put list markers in a Type 3 glyph with no ToUnicode
            // entry. PDFKit drops those markers even in a whole-page selection.
            if whole, result.preserved == 0, layout.complete, index.unmatched.isEmpty,
               !index.unavailable.isEmpty {
                return result
            }
            result.text = index.original(offsets) ?? result.text
            return result
        }

        return result
    }
}
