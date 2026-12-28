import PDFKit

enum PDFPageAction {
    case rotate(IndexSet, clockwise: Bool)
    case move(IndexSet, before: Int)
    case delete(IndexSet)
    case insertBlank(after: Int)
    case insert([PDFPart], at: Int)

    var changesPageTree: Bool {
        if case .rotate = self { return false }
        return true
    }
}

/// The same mapping updates each viewport, including other windows on this PDF.
struct PDFPageMapping {
    let newIndex: [Int?]
    let selection: IndexSet

    func position(_ old: ReadingPosition, in document: PDFDocument) -> ReadingPosition {
        if newIndex.indices.contains(old.pageIndex), let index = newIndex[old.pageIndex] {
            return ReadingPosition(pageIndex: index, point: old.point)
        }
        let index = newIndex.dropFirst(max(0, old.pageIndex)).compactMap { $0 }.first ?? document.pageCount - 1
        return .pageTop(pageIndex: index, pageBounds: document.page(at: index)!.bounds(for: .cropBox))
    }
}

extension Notification.Name {
    static let pdfPagesWillChange = Notification.Name("Serein.pdfPagesWillChange")
}

/// Keep the actual removed pages and the inverse of the operation. No document
/// snapshots are retained in the undo stack.
struct PDFPageEdit {
    private enum Operation {
        case rotate(Int)
        case reorder(IndexSet, [PDFPage], PageReferences)
        case insert([PDFPage])
        case remove([PDFPage], PageReferences)
    }

    private let operation: Operation
    private let indexes: IndexSet
    private let count: Int

    // Undo can cross a save, and a new edit can branch at the same stack depth.
    let previousRevision: UUID?
    let revision = UUID()

    init?(_ action: PDFPageAction, in document: PDFDocument, after revision: UUID?) throws {
        guard !action.changesPageTree || !document.hasFormFields else { throw PDFToolError.interactiveForm }
        previousRevision = revision
        let size = document.pageCount
        count = size
        func validate(_ pages: IndexSet) throws {
            guard let last = pages.last, last < size else { throw PDFToolError.emptySelection }
        }
        func retainedPages(_ indexes: IndexSet) throws -> [PDFPage] {
            try indexes.map { index in
                guard let page = document.page(at: index) else { throw PDFToolError.staleDocument }
                return page
            }
        }
        switch action {
        case .rotate(let pages, let clockwise):
            try validate(pages)
            indexes = pages
            operation = .rotate(clockwise ? 90 : -90)
        case .move(let pages, let before):
            try validate(pages)
            guard (0...size).contains(before) else { throw PDFToolError.staleDocument }
            let start = before - pages.count(in: 0..<before)
            let destination = IndexSet(integersIn: start..<(start + pages.count))
            guard pages != destination else { return nil }
            indexes = pages
            operation = .reorder(destination, try retainedPages(pages), PageReferences(document, changing: pages))
        case .delete(let pages):
            try validate(pages)
            guard pages.count < size else { throw PDFToolError.lastPage }
            indexes = pages
            operation = .remove(try retainedPages(pages), PageReferences(document, changing: pages))
        case .insertBlank(let index):
            guard (0..<size).contains(index), let neighbor = document.page(at: index) else {
                throw PDFToolError.staleDocument
            }
            let blank = PDFPage()
            blank.setBounds(neighbor.bounds(for: .mediaBox), for: .mediaBox)
            blank.setBounds(neighbor.bounds(for: .cropBox), for: .cropBox)
            blank.rotation = neighbor.rotation
            indexes = [index + 1]
            operation = .insert([blank])
        case .insert(let parts, let at):
            guard (0...size).contains(at) else { throw PDFToolError.staleDocument }
            let pages = try parts.flatMap(PDFPageAssembly.copyPages)
            guard !pages.isEmpty else { throw PDFToolError.emptySelection }
            indexes = IndexSet(integersIn: at..<(at + pages.count))
            operation = .insert(pages)
        }
    }

    func mapping(undo: Bool) -> PDFPageMapping {
        var order: [Int?] = (0..<count).map { $0 }
        var selection = indexes
        switch operation {
        case .rotate: break
        case .reorder(let destination, _, _):
            order = (0..<count).filter { !indexes.contains($0) }
            order.insert(contentsOf: indexes.map(Optional.some), at: destination.first!)
            if !undo { selection = destination }
        case .remove:
            order = (0..<count).filter { !indexes.contains($0) }
            if !undo { selection = [min(indexes.first!, order.count - 1)] }
        case .insert:
            order.insert(contentsOf: repeatElement(nil, count: indexes.count), at: indexes.first!)
            if undo { selection = [max(0, indexes.first! - 1)] }
        }
        if undo { return PDFPageMapping(newIndex: order, selection: selection) }
        var mapped: [Int?] = Array(repeating: nil, count: count)
        for (new, old) in order.enumerated() {
            if let old { mapped[old] = new }
        }
        return PDFPageMapping(newIndex: mapped, selection: selection)
    }

    func apply(to document: PDFDocument, undo: Bool, mapping: PDFPageMapping) {
        func insert(_ pages: [PDFPage]) {
            for (i, page) in zip(indexes, pages) { document.insert(page, at: i) }
        }
        func remove() {
            for i in indexes.reversed() { document.removePage(at: i) }
        }
        switch operation {
        case .rotate(let angle):
            for i in indexes {
                guard let page = document.page(at: i) else { continue }
                page.rotation = (page.rotation + (undo ? -angle : angle) + 360) % 360
            }
        case .reorder(let destination, let pages, let references):
            // PDFKit's exchangePage can raise after a removal and undo on a
            // lazily loaded PDF. Move the retained objects as a single block.
            let from = undo ? destination : indexes
            let to = undo ? indexes : destination
            for index in from.reversed() { document.removePage(at: index) }
            for (index, page) in zip(to, pages) { document.insert(page, at: index) }
            references.restore(in: document, mapping: undo ? nil : mapping)
        case .insert(let pages):
            if undo { remove() } else { insert(pages) }
        case .remove(let pages, let references):
            if undo {
                insert(pages)
                references.restore(in: document, mapping: nil)
            } else {
                for link in references.links { link.source.removeAnnotation(link.mark) }
                remove()
                references.restoreOutline(in: document, mapping: mapping)
            }
        }
    }
}

/// Page objects survive reordering, but their original PDF object references
/// do not. Rebind incoming destinations before PDFKit writes the new page tree.
private struct PageReferences {
    struct Link {
        let source: PDFPage
        let mark: PDFAnnotation
        let target: PDFPage
        let point: CGPoint
        let zoom: CGFloat
    }

    let outline: PDFOutlineSnapshot?
    var links: [Link] = []

    init(_ document: PDFDocument, changing pages: IndexSet) {
        outline = PDFOutlineSnapshot.capture(document)
        for index in 0..<document.pageCount {
            guard let source = document.page(at: index) else { continue }
            for mark in source.annotations where mark.type == "Link" {
                guard let destination = PDFPageAssembly.destination(of: mark), let target = destination.page,
                      pages.contains(document.index(for: target)) else { continue }
                links.append(Link(source: source, mark: mark, target: target, point: destination.point, zoom: destination.zoom))
            }
        }
    }

    func restore(in document: PDFDocument, mapping: PDFPageMapping?) {
        for link in links {
            let destination = PDFDestination(page: link.target, at: link.point)
            destination.zoom = link.zoom
            link.mark.action = PDFActionGoTo(destination: destination)
            if !link.source.annotations.contains(link.mark) { link.source.addAnnotation(link.mark) }
        }
        restoreOutline(in: document, mapping: mapping)
    }

    func restoreOutline(in document: PDFDocument, mapping: PDFPageMapping?) {
        guard let outline else { return }
        let root = PDFOutline()
        outline.appendChildren(to: root) { index in
            if let mapping {
                guard mapping.newIndex.indices.contains(index), let target = mapping.newIndex[index] else { return nil }
                return document.page(at: target)
            }
            return index < document.pageCount ? document.page(at: index) : nil
        }
        document.outlineRoot = root.numberOfChildren == 0 ? nil : root
    }
}
