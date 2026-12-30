import AppKit
import PDFKit

enum AnnotationMarkupType: String, CaseIterable, Sendable {
    case highlight = "Highlight"
    case underline = "Underline"
    case strikethrough = "Strikethrough"

    var pdfSubtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikethrough: .strikeOut
        }
    }

    var modeTitle: String {
        switch self {
        case .highlight: L10n.text("Highlight", "高亮")
        case .underline: L10n.text("Underline", "下划线")
        case .strikethrough: L10n.text("Strikethrough", "删除线")
        }
    }

    func matches(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == (self == .strikethrough ? "StrikeOut" : rawValue)
    }
}

enum HighlightService {
    static let defaultColor: NSColor = HighlightColor.default.nsColor

    static func selectionContainsText(_ selection: PDFSelection?) -> Bool {
        guard let text = selection?.string.map(PDFTextSanitizer.sanitize) else {
            return false
        }

        return text.isEmpty == false
    }

    @discardableResult
    static func applyHighlight(
        to selection: PDFSelection,
        color: NSColor = defaultColor,
        type: AnnotationMarkupType = .highlight,
        createdAt: Date = Date()
    ) -> [HighlightAnnotationRecord] {
        var records: [HighlightAnnotationRecord] = []
        let groupID = UUID().uuidString

        for (page, rects) in selectionRects(selection) {
            for bounds in rects {
                guard bounds.isNull == false, bounds.isEmpty == false else { continue }

                let annotation = PDFAnnotation(bounds: bounds, forType: type.pdfSubtype, withProperties: nil)
                annotation.color = type == .highlight ? color : color.withAlphaComponent(1)
                annotation.userName = groupID
                annotation.modificationDate = createdAt
                annotation.contents = nil
                page.addAnnotation(annotation)
                guard let document = page.document else { continue }
                records.append(
                    HighlightAnnotationRecord(
                        pageIndex: document.index(for: page),
                        annotation: annotation
                    )
                )
            }
        }

        return records
    }

    static func buildHighlightGroups(in document: PDFDocument) -> [DocumentHighlightGroup] {
        var groupedRecords: [String: [HighlightAnnotationRecord]] = [:]
        var orderedGroupIDs: [String] = []

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let annotations = page.annotations
                .filter { isMarkupAnnotation($0) }
                .sorted(by: annotationSortOrder)

            for annotation in annotations {
                let groupID = resolvedGroupID(for: annotation)
                if groupedRecords[groupID] == nil {
                    groupedRecords[groupID] = []
                    orderedGroupIDs.append(groupID)
                }
                groupedRecords[groupID]?.append(
                    HighlightAnnotationRecord(pageIndex: pageIndex, annotation: annotation)
                )
            }
        }

        return orderedGroupIDs.compactMap { groupID in
            highlightGroup(
                groupID: groupID,
                records: groupedRecords[groupID] ?? []
            )
        }
    }

    static func buildHighlightGroups(from records: [HighlightAnnotationRecord]) -> [DocumentHighlightGroup] {
        var groupedRecords: [String: [HighlightAnnotationRecord]] = [:]
        var orderedGroupIDs: [String] = []

        for record in records {
            let groupID = resolvedGroupID(for: record.annotation)
            if groupedRecords[groupID] == nil {
                groupedRecords[groupID] = []
                orderedGroupIDs.append(groupID)
            }
            groupedRecords[groupID]?.append(record)
        }

        return orderedGroupIDs.compactMap { groupID in
            highlightGroup(
                groupID: groupID,
                records: groupedRecords[groupID] ?? []
            )
        }
    }

    static func highlightAnnotation(at pointOnPage: NSPoint, on page: PDFPage) -> PDFAnnotation? {
        // PDFKit draws later annotations on top; prefer the topmost hit.
        page.annotations.last { annotation in
            isMarkupAnnotation(annotation) && annotation.bounds.contains(pointOnPage)
        }
    }

    static func prepareAnnotations(in document: PDFDocument) {
        guard document.canAddAnnotations else { return }
        var commentsByGroup: [String: Set<String>] = [:]
        let source = document.documentRef
        for pageIndex in 0..<document.pageCount {
            // Only at import: the original page dictionary cannot see unsaved
            // edits. Skip constructing PDFKit pages with no annotation entries.
            if let dictionary = source?.page(at: pageIndex + 1)?.dictionary,
               !PDFMarkupReader.containsMarkup(in: dictionary) { continue }
            guard let page = document.page(at: pageIndex) else { continue }
            let annotations = page.annotations
            PDFMarkupReader.restoreOpacity(on: page, annotations: annotations)
            // Older Serein files repeated /Contents on every line. Keep distinct notes.
            for annotation in annotations.sorted(by: annotationSortOrder) {
                guard isMarkupAnnotation(annotation),
                      let groupID = sereinGroupID(for: annotation),
                      let comment = annotation.contents, comment.isEmpty == false else { continue }
                if commentsByGroup[groupID, default: []].insert(comment).inserted == false {
                    annotation.contents = nil
                }
            }
        }
    }

    /// Removes the given annotation plus any Serein siblings sharing its UUID group id.
    /// External annotations use their own `/NM` identity and are removed individually.
    /// Returns the removed annotations with their original page indexes, in page order.
    @discardableResult
    static func removeHighlightGroup(
        containing annotation: PDFAnnotation,
        in document: PDFDocument
    ) -> [HighlightAnnotationRecord] {
        guard let groupID = sereinGroupID(for: annotation) else {
            let pageIndex = annotation.page.map { document.index(for: $0) } ?? 0
            annotation.page?.removeAnnotation(annotation)
            return [HighlightAnnotationRecord(pageIndex: pageIndex, annotation: annotation)]
        }

        var records: [HighlightAnnotationRecord] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let victims = page.annotations.filter {
                isMarkupAnnotation($0) && sereinGroupID(for: $0) == groupID
            }
            for victim in victims {
                page.removeAnnotation(victim)
                records.append(HighlightAnnotationRecord(pageIndex: pageIndex, annotation: victim))
            }
        }
        return records
    }

    /// Re-adds previously removed highlight annotations to their original pages.
    static func reinsertHighlights(_ records: [HighlightAnnotationRecord], in document: PDFDocument) {
        for record in records {
            guard let page = document.page(at: record.pageIndex) else { continue }
            page.addAnnotation(record.annotation)
        }
    }

    /// Removes the given highlight annotations from their original pages.
    static func removeHighlights(_ records: [HighlightAnnotationRecord], in document: PDFDocument) {
        for record in records {
            guard let page = document.page(at: record.pageIndex) else { continue }
            page.removeAnnotation(record.annotation)
        }
    }

    @discardableResult
    static func updateComment(_ comment: String, for records: [HighlightAnnotationRecord]) -> Bool {
        let normalizedComment = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : comment
        var didChange = false
        var changedAnnotationsByPage: [PDFPage: Set<PDFAnnotation>] = [:]

        for (index, record) in records.sorted(by: recordSortOrder).enumerated() {
            let contents = index == 0 ? normalizedComment : nil
            guard record.annotation.contents != contents else { continue }
            record.annotation.contents = contents
            if let page = record.annotation.page {
                changedAnnotationsByPage[page, default: []].insert(record.annotation)
            }
            didChange = true
        }

        // PDFKit does not rebuild comment icons when /Contents changes, even
        // after annotationsChanged(on:). Reattach the affected suffix so its
        // native views refresh without changing annotation identity or stacking.
        for (page, changedAnnotations) in changedAnnotationsByPage {
            let annotations = page.annotations
            guard let firstChangedIndex = annotations.firstIndex(where: changedAnnotations.contains) else { continue }
            let suffix = annotations[firstChangedIndex...]
            suffix.forEach(page.removeAnnotation)
            suffix.forEach(page.addAnnotation)
        }

        return didChange
    }

    @discardableResult
    static func updateColor(_ color: NSColor, for records: [HighlightAnnotationRecord]) -> Bool {
        let rgb = ThemeHexColor(color: color)
        var didChange = false
        for record in records {
            let mark = record.annotation
            guard ThemeHexColor(color: mark.color) != rgb else { continue }
            mark.color = AnnotationMarkupType.highlight.matches(mark) ? color : color.withAlphaComponent(1)
            didChange = true
        }
        return didChange
    }

    static func groupIDs(for records: [HighlightAnnotationRecord]) -> Set<String> {
        Set(records.map { resolvedGroupID(for: $0.annotation) })
    }

    private static func selectionRects(_ selection: PDFSelection) -> [(PDFPage, [CGRect])] {
        if let math = selection as? MathPDFSelection {
            return math.pages.map { ($0, math.rects(on: $0)) }
        }
        let lineSelections = selection.selectionsByLine()
        return (lineSelections.isEmpty ? [selection] : lineSelections).flatMap { line in
            line.pages.map { ($0, [line.bounds(for: $0)]) }
        }
    }

    static func isMarkupAnnotation(_ annotation: PDFAnnotation) -> Bool {
        AnnotationMarkupType.allCases.contains { $0.matches(annotation) }
    }

    private static func resolvedGroupID(for annotation: PDFAnnotation) -> String {
        if let groupID = sereinGroupID(for: annotation) {
            return groupID
        }

        return "external:\(externalAnnotationID(for: annotation))"
    }

    private static func sereinGroupID(for annotation: PDFAnnotation) -> String? {
        guard let rawValue = annotation.userName?.trimmingCharacters(in: .whitespacesAndNewlines),
              let groupID = UUID(uuidString: rawValue) else { return nil }
        return groupID.uuidString
    }

    private static func externalAnnotationID(for annotation: PDFAnnotation) -> String {
        if let rawValue = annotation.value(forAnnotationKey: .name) as? String {
            let annotationID = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if annotationID.isEmpty == false {
                return annotationID
            }
        }

        // Reading an external PDF must not mutate it. Object identity is enough to keep
        // an unnamed annotation independent for the lifetime of the loaded document.
        return String(describing: ObjectIdentifier(annotation))
    }

    static func annotationSortOrder(_ lhs: PDFAnnotation, _ rhs: PDFAnnotation) -> Bool {
        let lhsBounds = lhs.bounds
        let rhsBounds = rhs.bounds
        if lhsBounds.maxY != rhsBounds.maxY {
            return lhsBounds.maxY > rhsBounds.maxY
        }
        if lhsBounds.minX != rhsBounds.minX {
            return lhsBounds.minX < rhsBounds.minX
        }
        return lhsBounds.width < rhsBounds.width
    }

    private static func recordSortOrder(_ lhs: HighlightAnnotationRecord, _ rhs: HighlightAnnotationRecord) -> Bool {
        if lhs.pageIndex != rhs.pageIndex {
            return lhs.pageIndex < rhs.pageIndex
        }
        return annotationSortOrder(lhs.annotation, rhs.annotation)
    }

    private static func highlightGroup(
        groupID: String,
        records unsortedRecords: [HighlightAnnotationRecord]
    ) -> DocumentHighlightGroup? {
        let records = unsortedRecords.sorted(by: recordSortOrder)
        guard let firstRecord = records.first else { return nil }

        let primarySelection = annotationSelection(for: firstRecord)
        let snippet = records.enumerated()
            .compactMap { index, record in
                let selection = index == 0 ? primarySelection : annotationSelection(for: record)
                return selection?.string.map(PDFTextSanitizer.sanitize)
            }
            .filter { $0.isEmpty == false }
            .joined(separator: " ")
        var seenComments: Set<String> = []
        let comment = records
            .compactMap(\.annotation.contents)
            .filter {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    && seenComments.insert($0).inserted
            }
            .joined(separator: "\n\n")

        return DocumentHighlightGroup(
            groupID: groupID,
            pageIndex: firstRecord.pageIndex,
            snippet: snippet,
            color: HighlightColor(pdfColor: firstRecord.annotation.color),
            createdAt: records.compactMap(\.annotation.modificationDate).min(),
            comment: comment,
            primarySelection: primarySelection,
            records: records
        )
    }

    private static func annotationSelection(for record: HighlightAnnotationRecord) -> PDFSelection? {
        guard let page = record.annotation.page else { return nil }
        return page.selection(for: record.annotation.bounds)
    }
}
