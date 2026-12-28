import AppKit
import PDFKit

enum PDFToolError: LocalizedError {
    case emptySelection, lastPage, staleDocument, invalidImage, exportFailed, interactiveForm
    case restricted(String), sourceFile(String), badRange(String)

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            L10n.text("Select at least one page.", "请至少选择一页。")
        case .lastPage:
            L10n.text("Keep at least one page in the PDF.", "PDF 至少要保留一页。")
        case .staleDocument:
            L10n.text("The PDF has changed. Select the pages again.", "文档已更改，请重新选择页面。")
        case .interactiveForm:
            L10n.text("To keep this form fillable, use an editable copy. To reorganize pages, create a flattened copy first.",
                      "如需继续填写表单，请保留可编辑副本。整理页面前，请先导出固定批注副本。")
        case .invalidImage:
            L10n.text("The image could not be read.", "无法读取这张图片。")
        case .exportFailed:
            L10n.text("Couldn’t create the PDF.", "无法生成 PDF。")
        case .restricted(let title):
            L10n.text("“\(title)” does not allow this operation.", "「\(title)」不允许执行此操作。")
        case .sourceFile(let title):
            L10n.text("Choose another name to keep “\(title)” intact.", "请选择其他文件名，以保留「\(title)」。")
        case .badRange(let title):
            L10n.text("Check the page range for “\(title)”. Use numbers such as 1–3, 5.",
                      "请检查「\(title)」的页码范围，例如 1–3, 5。")
        }
    }
}

/// A source is retained only for the lifetime of the merge sheet or an export.
struct PDFPart {
    let document: PDFDocument
    let title: String
    let url: URL?
    var pages: IndexSet
    let rewriteText: Bool

    init(document: PDFDocument, title: String, url: URL? = nil, pages: IndexSet? = nil, rewriteText: Bool = false) throws {
        guard document.canExtractPages, document.pageCount > 0 else {
            throw PDFToolError.restricted(title)
        }
        self.document = document
        self.title = title
        self.url = url
        self.rewriteText = rewriteText
        self.pages = pages ?? IndexSet(integersIn: 0..<document.pageCount)
        guard !self.pages.isEmpty, self.pages.last! < document.pageCount else { throw PDFToolError.emptySelection }
    }

    func flatteningForm() throws -> PDFPart {
        guard document.hasFormFields else { return self }
        let data = try FixedPDFService.data(from: document, flattenForm: true)
        guard let copy = PDFDocument(data: data) else { throw PDFToolError.exportFailed }
        return try PDFPart(document: copy, title: title, url: url, pages: pages)
    }

    var rangeLabel: String {
        if pages.count == document.pageCount { return "" }
        return pages.rangeView.map { range in
            range.count == 1 ? "\(range.lowerBound + 1)" : "\(range.lowerBound + 1)–\(range.upperBound)"
        }.joined(separator: ", ")
    }

    mutating func selectPages(_ expression: String) throws {
        let input = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty {
            pages = IndexSet(integersIn: 0..<document.pageCount)
            return
        }
        var result = IndexSet()
        for field in input.split(omittingEmptySubsequences: false, whereSeparator: { ",，".contains($0) }) {
            let bounds = field.split(omittingEmptySubsequences: false, whereSeparator: { "-–—".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...2).contains(bounds.count), let first = Int(bounds[0]), let last = Int(bounds.last!),
                  first >= 1, last >= first, last <= document.pageCount else { throw PDFToolError.badRange(title) }
            result.insert(integersIn: (first - 1)..<last)
        }
        pages = result
    }
}

/// The reader's outline model resolves destinations for scrolling and omits
/// external actions. Editing needs the original coordinates, zoom and actions.
struct PDFOutlineSnapshot {
    private enum Target {
        case page(Int, CGPoint, CGFloat)
        case action(PDFAction)
    }

    private let label: String?
    private let isOpen: Bool
    private let target: Target?
    private let children: [PDFOutlineSnapshot]

    static func capture(_ document: PDFDocument) -> PDFOutlineSnapshot? {
        document.outlineRoot.map { PDFOutlineSnapshot($0, in: document) }
    }

    private init(_ node: PDFOutline, in document: PDFDocument) {
        label = node.label
        isOpen = node.isOpen
        if let action = node.action, !(action is PDFActionGoTo) {
            target = .action(action)
        } else if let destination = node.destination ?? (node.action as? PDFActionGoTo)?.destination,
                  let page = destination.page {
            target = .page(document.index(for: page), destination.point, destination.zoom)
        } else {
            target = nil
        }
        children = (0..<node.numberOfChildren).compactMap { index in
            node.child(at: index).map { PDFOutlineSnapshot($0, in: document) }
        }
    }

    func appendChildren(to parent: PDFOutline, pageAt: (Int) -> PDFPage?) {
        for node in children {
            let item = PDFOutline()
            item.label = node.label
            switch node.target {
            case .page(let index, let point, let zoom):
                if let page = pageAt(index) {
                    let destination = PDFDestination(page: page, at: point)
                    destination.zoom = zoom
                    item.destination = destination
                } else if node.children.isEmpty {
                    continue
                }
            case .action(let action):
                item.action = action.copy() as? PDFAction
            case nil: break
            }
            node.appendChildren(to: item, pageAt: pageAt)
            item.isOpen = node.isOpen
            parent.insertChild(item, at: parent.numberOfChildren)
        }
    }
}

enum PDFPageAssembly {
    static func compose(_ parts: [PDFPart]) throws -> PDFDocument {
        guard !parts.isEmpty else { throw PDFToolError.emptySelection }
        let result = PDFDocument()
        let root = PDFOutline()
        for part in parts {
            let pages = try copyPages(part)
            for page in pages { result.insert(page, at: result.pageCount) }
            let parent: PDFOutline
            if parts.count > 1 {
                parent = PDFOutline()
                parent.label = part.title
                parent.destination = PDFDestination(page: pages[0], at: top(of: pages[0]))
                root.insertChild(parent, at: root.numberOfChildren)
            } else {
                parent = root
            }
            let targets = Dictionary(uniqueKeysWithValues: zip(part.pages, pages))
            PDFOutlineSnapshot.capture(part.document)?.appendChildren(to: parent) { targets[$0] }
        }
        if root.numberOfChildren > 0 { result.outlineRoot = root }
        return result
    }

    static func copyPages(_ part: PDFPart) throws -> [PDFPage] {
        guard !part.document.hasFormFields else { throw PDFToolError.interactiveForm }
        guard !part.pages.isEmpty, part.pages.last! < part.document.pageCount else { throw PDFToolError.staleDocument }
        // PDFPage.copy() alone can share PDFKit's mutable annotation collection.
        // Detach before removing or relinking anything, even on a failed export.
        let detached = try snapshot(of: part.document, rewriteText: part.rewriteText).document
        let copied = try part.pages.map { index -> PDFPage in
            guard let source = detached.page(at: index) else { throw PDFToolError.exportFailed }
            PDFMarkupReader.restoreOpacity(on: source, annotations: source.annotations)
            guard let page = source.copy() as? PDFPage else { throw PDFToolError.exportFailed }
            return page
        }
        let pagesByIndex = Dictionary(uniqueKeysWithValues: zip(part.pages, copied))
        for (index, copy) in zip(part.pages, copied) {
            guard let original = part.document.page(at: index) else { throw PDFToolError.staleDocument }
            // A copied GoTo still points to the old PDFPage. Resolve it on the source
            // before inserting the copies, including when only a subset survives.
            for link in copy.annotations where link.type == "Link" {
                copy.removeAnnotation(link)
            }
            copyLinks(from: original, to: copy, pages: pagesByIndex)
        }
        return copied
    }

    static func copyLinks(from original: PDFPage, to copy: PDFPage, pages: [Int: PDFPage]) {
        guard let source = original.document else { return }
        for link in original.annotations where link.type == "Link" {
            let new = PDFAnnotation(bounds: link.bounds, forType: .link, withProperties: nil)
            if let destination = destination(of: link), let target = destination.page {
                guard let page = pages[source.index(for: target)] else { continue }
                let mapped = PDFDestination(page: page, at: destination.point)
                mapped.zoom = destination.zoom
                new.action = PDFActionGoTo(destination: mapped)
            } else if let url = link.url {
                new.action = PDFActionURL(url: url)
            } else if let action = link.action, !(action is PDFActionGoTo) {
                new.action = action
            } else {
                continue
            }
            new.color = link.color
            let border = PDFBorder()
            border.lineWidth = link.border?.lineWidth ?? 0
            new.border = border
            copy.addAnnotation(new)
        }
    }

    static func destination(of link: PDFAnnotation) -> PDFDestination? {
        (link.action as? PDFActionGoTo)?.destination ?? link.destination
    }

    private static func top(of page: PDFPage) -> CGPoint {
        let box = page.bounds(for: .cropBox)
        return CGPoint(x: box.minX, y: box.maxY)
    }

    static func data(for document: PDFDocument, rewriteText: Bool = false) throws -> Data {
        try snapshot(of: document, rewriteText: rewriteText).data
    }

    // Callers that need a detached document can reuse the validated copy.
    static func snapshot(of document: PDFDocument, rewriteText: Bool) throws -> (data: Data, document: PDFDocument) {
        guard let data = document.dataRepresentation(), let check = PDFDocument(data: data),
              check.pageCount == document.pageCount, check.pageCount > 0 else { throw PDFToolError.exportFailed }
        guard rewriteText, !document.hasFormFields else { return (data, check) }
        // PDFKit's incremental writer can omit /Length on embedded CJK font
        // streams. A page-tree change requests a full write on the snapshot,
        // without touching any page, destination or viewport of the live PDF.
        check.insert(PDFPage(), at: check.pageCount)
        check.removePage(at: check.pageCount - 1)
        return try snapshot(of: check, rewriteText: false)
    }
}

extension DocumentStore {
    func editableCopyData(for sessionID: UUID) throws -> Data {
        let id = documentSessionID(for: sessionID)
        let document = try pdfDocument(for: id)
        return try PDFPageAssembly.data(for: document, rewriteText: session(for: id)?.needsFullTextWrite == true)
    }

    /// Use a snapshot when a tab has unpublished changes, including custom stamp
    /// appearance streams. Never save a source document merely to export a copy.
    func pdfPart(at url: URL, pages: IndexSet? = nil) throws -> PDFPart {
        let normalized = Self.normalizedDocumentURL(url)
        let session = sessions.first { !$0.isBlank && $0.url == normalized && $0.isDirty }
        let document: PDFDocument?
        if let session {
            let current = try pdfDocument(for: session.id)
            guard current.canExtractPages else { throw PDFToolError.restricted(session.title) }
            document = try PDFPageAssembly.snapshot(of: current, rewriteText: session.needsFullTextWrite).document
        } else {
            document = PDFDocument(url: normalized)
        }
        guard let document else { throw DocumentStoreError.unreadableDocument(url) }
        return try PDFPart(document: document, title: url.deletingPathExtension().lastPathComponent, url: normalized, pages: pages)
    }

    func checkPDFOutput(_ url: URL, sources: [URL] = []) throws {
        let target = Self.normalizedDocumentURL(url)
        let protected = sources + sessions.filter { !$0.isBlank }.map(\.url)
        if protected.contains(where: { Self.normalizedDocumentURL($0) == target }) {
            throw PDFToolError.sourceFile(url.lastPathComponent)
        }
    }
}
