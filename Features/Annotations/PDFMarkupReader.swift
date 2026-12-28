import PDFKit

/// Read only the original page entries, before any in-memory editing.
enum PDFMarkupReader {
    static func containsMarkup(in page: CGPDFDictionaryRef) -> Bool {
        var entries: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(page, "Annots", &entries), let entries else { return false }
        return (0..<CGPDFArrayGetCount(entries)).contains { index in
            guard let (_, type) = annotation(in: entries, at: index) else { return false }
            return type == "Highlight" || type == "Underline" || type == "StrikeOut"
        }
    }

    private static func annotation(in entries: CGPDFArrayRef, at index: Int) -> (CGPDFDictionaryRef, String)? {
        var entry: CGPDFDictionaryRef?
        var subtype: UnsafePointer<CChar>?
        guard CGPDFArrayGetDictionary(entries, index, &entry), let entry,
              CGPDFDictionaryGetName(entry, "Subtype", &subtype), let subtype else { return nil }
        return (entry, String(cString: subtype))
    }

    /// PDFKit exposes /C as opaque RGB even for translucent highlights.
    static func restoreOpacity(on page: PDFPage, annotations: [PDFAnnotation]) {
        guard annotations.contains(where: AnnotationMarkupType.highlight.matches),
              let dictionary = page.pageRef?.dictionary else { return }
        var entries: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &entries), let entries else { return }

        // PDFKit can omit popups. Match the highlight subsequence and verify
        // the rectangle before transferring any appearance information.
        var marks = annotations.lazy.filter(AnnotationMarkupType.highlight.matches).makeIterator()
        for index in 0..<CGPDFArrayGetCount(entries) {
            guard let (entry, type) = annotation(in: entries, at: index), type == "Highlight" else { continue }
            guard let mark = marks.next() else { return }
            guard !mark.hasAppearanceStream, mark.color.alphaComponent == 1,
                  matches(mark.bounds, entry), let opacity = fillOpacity(entry), (0..<1).contains(opacity) else { continue }
            mark.color = mark.color.withAlphaComponent(opacity)
        }
    }

    private static func matches(_ bounds: CGRect, _ entry: CGPDFDictionaryRef) -> Bool {
        var rect: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(entry, "Rect", &rect), let rect else { return false }
        var numbers = [CGPDFReal](repeating: 0, count: 4)
        guard numbers.indices.allSatisfy({ CGPDFArrayGetNumber(rect, $0, &numbers[$0]) }) else { return false }
        let frame = CGRect(x: numbers[0], y: numbers[1], width: numbers[2] - numbers[0], height: numbers[3] - numbers[1])
        return abs(frame.minX - bounds.minX) < 0.01 && abs(frame.minY - bounds.minY) < 0.01
            && abs(frame.maxX - bounds.maxX) < 0.01 && abs(frame.maxY - bounds.maxY) < 0.01
    }

    private static func fillOpacity(_ entry: CGPDFDictionaryRef) -> CGFloat? {
        var constant: CGPDFReal = 1
        if CGPDFDictionaryGetNumber(entry, "CA", &constant) { return constant }
        var appearance: CGPDFDictionaryRef?, resources: CGPDFDictionaryRef?, states: CGPDFDictionaryRef?
        var stream: CGPDFStreamRef?
        guard CGPDFDictionaryGetDictionary(entry, "AP", &appearance), let appearance,
              CGPDFDictionaryGetStream(appearance, "N", &stream), let stream,
              let normal = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetDictionary(normal, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "ExtGState", &states), let states else { return nil }

        // A multi-opacity appearance cannot be represented by one NSColor.
        var opacity: CGFloat?
        CGPDFDictionaryApplyBlock(states, { _, object, _ in
            var state: CGPDFDictionaryRef?
            var value: CGPDFReal = 1
            guard CGPDFObjectGetValue(object, .dictionary, &state), let state,
                  CGPDFDictionaryGetNumber(state, "ca", &value) else { return true }
            if let previous = opacity, previous != value {
                opacity = nil
                return false
            }
            opacity = value
            return true
        }, nil)
        return opacity
    }
}
