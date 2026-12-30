import Foundation
import PDFKit

/// Owned by the document store so split panes share both work in flight and parsed
/// value data. A copy can wait for a worker. Mouse hit-testing needs an immediate
/// answer, so only a direct interaction can request synchronous layout.
@MainActor
final class MathPageCache {
    private final class Entry {
        weak var document: PDFDocument?
        let number: Int
        let rotation: Int
        let crop: CGRect
        var task: Task<MathSelectionPage?, Never>?
        var result: MathSelectionPage?
        private var unindexed: MathPage?

        var layout: MathPage? { result?.layout ?? unindexed }

        // A click only needs the line geometry. Asking PDFKit for a text range
        // per scalar can cost more than parsing the entire page drawing.
        func prepareHitTest(_ drawing: MathDrawing) {
            unindexed = try? MathPage(drawing)
        }

        @MainActor
        func indexed(on page: PDFPage) -> MathSelectionPage? {
            if let layout = unindexed {
                unindexed = nil
                if let text = MathPageText(page) {
                    result = MathSelectionPage(layout: layout, text: text)
                }
            }
            return result
        }

        init(_ page: PDFPage, in document: PDFDocument) {
            self.document = document
            number = document.index(for: page)
            rotation = page.rotation
            crop = page.bounds(for: .cropBox)
        }

        func matches(_ page: PDFPage, in document: PDFDocument) -> Bool {
            self.document === document && number == document.index(for: page)
                && rotation == page.rotation && crop == page.bounds(for: .cropBox)
        }
    }

    private var entries: [Entry] = []
    private static let pageLimit = 6
    private static let glyphLimit = 18_000

    func invalidate(_ document: PDFDocument? = nil) {
        entries.removeAll { entry in
            guard document == nil || entry.document == nil || entry.document === document else { return false }
            entry.task?.cancel()
            return true
        }
    }

    private func find(_ page: PDFPage, in document: PDFDocument) -> Entry? {
        guard let i = entries.firstIndex(where: { $0.matches(page, in: document) }) else { return nil }
        let entry = entries.remove(at: i)
        entries.append(entry)
        return entry
    }

    private func trim() {
        entries.removeAll {
            if $0.document == nil { $0.task?.cancel(); return true }
            return false
        }
        var count = entries.reduce(0) { $0 + ($1.layout?.letters.count ?? 0) }
        while entries.count > Self.pageLimit || (entries.count > 1 && count > Self.glyphLimit) {
            let old = entries.removeFirst()
            old.task?.cancel()
            count -= old.layout?.letters.count ?? 0
        }
    }

    func cached(_ page: PDFPage) -> MathSelectionPage? {
        guard let document = page.document, document.canCopyContents else { return nil }
        return find(page, in: document)?.result
    }

    private func prepare(_ page: PDFPage, in document: PDFDocument, synchronous: Bool) -> Entry {
        if let current = find(page, in: document) { return current }
        let entry = Entry(page, in: document)
        entries.append(entry)
        trim()
        guard let drawing = page.pageRef.flatMap(PDFMathScanner.read) else { return entry }
        // Hundreds of fraction bars require more work than thousands of
        // inert scatter-plot markers. Only the former trigger rule analysis.
        if synchronous && drawing.glyphs.count <= 8_000 &&
            drawing.shapes.lazy.filter(\.rule).prefix(256).count < 256 {
            entry.prepareHitTest(drawing)
            trim()
        } else if let text = MathPageText(page) {
            entry.task = Task.detached(priority: .userInitiated) {
                try? MathSelectionPage(drawing, text: text)
            }
            if synchronous {
                Task { [weak self, weak page] in
                    guard let page else { return }
                    _ = await self?.finish(entry, on: page)
                }
            }
        }
        return entry
    }

    func layoutForHitTesting(_ page: PDFPage) -> MathPage? {
        guard let document = page.document, document.canCopyContents else { return nil }
        return prepare(page, in: document, synchronous: true).layout
    }

    func forInteraction(_ page: PDFPage) -> MathSelectionPage? {
        guard let document = page.document, document.canCopyContents else { return nil }
        return prepare(page, in: document, synchronous: true).indexed(on: page)
    }

    func load(_ page: PDFPage) async -> MathSelectionPage? {
        guard let document = page.document, document.canCopyContents, !Task.isCancelled else { return nil }
        let entry = prepare(page, in: document, synchronous: false)
        return await finish(entry, on: page)
    }

    private func finish(_ entry: Entry, on page: PDFPage) async -> MathSelectionPage? {
        if let task = entry.task {
            let value = await task.value
            guard !task.isCancelled, let document = page.document, entry.matches(page, in: document),
                  document.canCopyContents, entries.contains(where: { $0 === entry }) else { return nil }
            entry.task = nil
            entry.result = value
            trim()
        }
        return entry.indexed(on: page)
    }

    func copy(_ selection: PDFSelection, in document: PDFDocument) async -> MathCopyResult? {
        let pages = selection.pages
        guard document.canCopyContents, !pages.isEmpty else { return nil }
        var output = MathCopyResult()
        for page in pages {
            guard page.document === document, !Task.isCancelled else { return nil }
            let offsets = MathTextIndex.offsets(of: selection, on: page)
            let parsed = await load(page)
            guard !Task.isCancelled, page.document === document, document.canCopyContents else { return nil }
            let glyphs = (selection as? MathPDFSelection)?.glyphs(on: page)
            if let parsed, !offsets.isEmpty || glyphs != nil {
                output.append(parsed.copy(offsets, glyphs: glyphs))
            } else {
                let text = offsets.rangeView.compactMap { page.selection(for: NSRange($0))?.string }
                    .joined(separator: "\n")
                output.append(MathCopyResult(text: text, preserved: 1))
            }
            if pages.count > 1 { await Task.yield() }
        }
        if output.recognized == 0, output.preserved > 0, let raw = selection.string { output.text = raw }
        return output.text.isEmpty ? nil : output
    }
}
