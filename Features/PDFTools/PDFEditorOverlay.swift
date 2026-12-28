import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Instantiated only while this pane is editing. All committed objects live
/// on the PDF page, so other windows and undo use the same document state.
final class PDFEditorOverlay: NSView {
    weak var reader: ReaderViewController?
    private let sessionID: UUID
    let documentID: UUID
    let strip: PDFToolStrip
    var pdfView: PDFView? { reader?.pdfView }
    private var tools: [PDFMarkupTool: ReaderCardButton] = [:]
    private var styleButton: ReaderCardButton!
    private var deleteButton: ReaderCardButton!
    private var undoButton: ReaderCardButton!
    private var redoButton: ReaderCardButton!
    private var inspector: NSPopover?
    private(set) var tool = PDFMarkupTool.select
    private(set) var selected: PDFAnnotation?
    var textStyle = PDFMarkupStyle()
    var penStyle = PDFMarkupStyle()
    var signatureStyle = PDFMarkupStyle()
    var gesture: Gesture?
    var draft: TextDraft?
    var menuAnchor: CGPoint?

    init(reader: ReaderViewController, sessionID: UUID) {
        self.reader = reader
        self.sessionID = sessionID
        // A comparison pane can be removed from the workspace before the
        // text view ends editing. Its underlying document still owns the edit.
        documentID = reader.documentStore.documentSessionID(for: sessionID)
        strip = PDFToolStrip(identifier: "editTools", store: reader.documentStore)
        penStyle.color = PDFMarkupStyle.colors[4]
        signatureStyle.color = PDFMarkupStyle.colors[1]
        signatureStyle.lineWidth = 1.5
        super.init(frame: reader.pdfContainerView.bounds)
        identifier = .init("pdfEditor")
        autoresizingMask = [.width, .height]
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
        for tool in PDFMarkupTool.allCases {
            if tool == .rectangle { strip.divider() }
            tools[tool] = strip.button("edit.\(tool.rawValue)", tool.symbol, tool.label) { [weak self] _ in
                self?.choose(tool)
            }
        }
        strip.divider()
        styleButton = strip.button("edit.style", "paintpalette", L10n.text("Style", "样式")) { [weak self] sender in
            self?.showInspector(from: sender)
        }
        deleteButton = strip.button("edit.delete", "trash", L10n.text("Delete", "删除")) { [weak self] _ in
            self?.deleteSelection()
        }
        strip.divider()
        undoButton = strip.button("edit.undo", "arrow.uturn.backward", L10n.text("Undo", "撤销")) { [weak self] _ in
            self?.undo()
        }
        redoButton = strip.button("edit.redo", "arrow.uturn.forward", L10n.text("Redo", "重做")) { [weak self] _ in
            self?.redo()
        }
        strip.button("edit.done", "checkmark", L10n.text("Done", "完成"), pinned: true) { [weak self] _ in
            self?.reader?.endPDFEditing()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    func finish() {
        inspector?.close()
        strip.removeFromSuperview()
        removeFromSuperview()
    }

    func refresh() {
        guard let reader else { return }
        if let selected, !isAttached(selected) { self.selected = nil }
        for (key, button) in tools { button.emphasized = key == tool }
        deleteButton.isEnabled = selected != nil
        undoButton.isEnabled = reader.hasUndoableHighlight
        redoButton.isEnabled = reader.hasRedoableHighlight
        styleButton.isEnabled = selected?.markupTool != .image
        let options = reader.documentStore.appConfiguration.layout.pdfToolbar
        strip.isHidden = !reader.isFocusedReader || !options.isVisible(usingTools: true)
        if !strip.isHidden { strip.refresh() }
        (inspector?.contentViewController as? PDFMarkupInspector)?.refresh(usesGlass: reader.documentStore.appConfiguration.layout.usesGlass)
        needsDisplay = true
    }

    private func isAttached(_ mark: PDFAnnotation) -> Bool {
        guard let page = mark.page, page.document === pdfView?.document else { return false }
        return page.annotations.contains { $0 === mark }
    }

    func select(_ mark: PDFAnnotation?, using next: PDFMarkupTool = .select) {
        selected = mark
        tool = next
        window?.invalidateCursorRects(for: self)
        refresh()
    }

    func choose(_ next: PDFMarkupTool) {
        guard finishText() else { return }
        inspector?.close()
        gesture = nil
        window?.makeFirstResponder(self)
        switch next {
        case .image: chooseImage()
        case .signature: chooseSignature()
        default: select(nil, using: next)
        }
    }

    var styleTool: PDFMarkupTool { selected?.markupTool ?? (draft == nil ? tool : .text) }

    func showInspector(from sender: NSView?) {
        guard finishText() else { return }
        guard let reader, styleTool != .image else { return }
        if let inspector, inspector.isShown { inspector.close(); return }
        let current = styleTool
        let text = current == .text || current == .select
        let style = selected.map(PDFMarkupStyle.init(mark:)) ?? (text ? textStyle : penStyle)
        let controller = PDFMarkupInspector(text: text, style: style)
        controller.onChange = { [weak self] style in
            self?.applyStyle(style, for: current)
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        inspector = popover
        let point = menuAnchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let rect = sender.map { convert($0.bounds, from: $0) } ?? CGRect(origin: point, size: CGSize(width: 1, height: 1))
        let edge: NSRectEdge = switch reader.documentStore.appConfiguration.layout.pdfToolbar.edge {
        case .left: .maxX
        case .right: .minX
        case .top: .minY
        case .bottom: .maxY
        }
        popover.show(relativeTo: rect, of: self, preferredEdge: edge)
        controller.refresh(usesGlass: reader.documentStore.appConfiguration.layout.usesGlass)
    }

    func applyStyle(_ style: PDFMarkupStyle, for kind: PDFMarkupTool) {
        guard kind == styleTool else { return }
        switch kind {
        case .text, .select: textStyle = style
        case .signature: signatureStyle = style
        default: penStyle = style
        }
        if let selected, let page = selected.page,
           let replacement = PDFMarkup.restyled(selected, bounds: selected.bounds, style: style) {
            guard replace(selected, with: replacement, on: page) else { return }
            if kind == .text, let font = replacement.font, font.pointSize != style.font.pointSize {
                (inspector?.contentViewController as? PDFMarkupInspector)?.showFittedFont(font)
            }
        }
    }

    @discardableResult
    func replace(_ old: PDFAnnotation?, with new: PDFAnnotation?, on page: PDFPage, using next: PDFMarkupTool = .select) -> Bool {
        guard let reader, reader.displayedSessionID == sessionID, page.document === pdfView?.document else { return false }
        do {
            try reader.documentStore.replaceMarkup(old, with: new, on: page, for: documentID)
            select(next == .select ? new : nil, using: next)
            return true
        } catch {
            present(error)
            return false
        }
    }

    func setBounds(_ rect: CGRect, for mark: PDFAnnotation) {
        guard let reader, let page = mark.page, isAttached(mark), rect != mark.bounds else { return }
        // Moving /Rect alone leaves PDFKit's absolute /InkList and /L behind.
        let hasPath = mark.type == "Ink" || mark.type == "Line"
        if mark.markupTool == .image || (!hasPath && rect.size == mark.bounds.size) {
            do { try reader.documentStore.moveMarkup(mark, to: rect, on: page, for: documentID) }
            catch { present(error) }
        } else {
            var style = PDFMarkupStyle(mark: mark)
            if mark.markupTool == .text { style.setSize((style.font.pointSize * rect.width / mark.bounds.width).rounded()) }
            if let replacement = PDFMarkup.restyled(mark, bounds: rect, style: style) {
                replace(mark, with: replacement, on: page)
            }
        }
    }

    @objc func deleteSelection() {
        guard let selected, let page = selected.page else { return }
        replace(selected, with: nil, on: page)
    }

    @objc func undo() {
        guard finishText() else { return }
        _ = reader?.undoLastHighlight()
    }

    @objc func redo() {
        guard finishText() else { return }
        _ = reader?.redoLastHighlight()
    }

    private func chooseImage() {
        guard let window, window.attachedSheet == nil, let (page, center) = insertionLocation() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.insertImage(url, on: page, at: center)
        }
    }

    @discardableResult
    func insertImage(_ url: URL, on page: PDFPage, at center: CGPoint) -> Bool {
        guard page.document === pdfView?.document else { return false }
        do {
            let image = try PDFMarkup.readImage(at: url)
            let mark = PDFMarkup.image(image, centeredAt: center, on: page)
            return replace(nil, with: mark, on: page)
        } catch {
            present(error)
            return false
        }
    }

    private func chooseSignature() {
        guard let window, window.attachedSheet == nil, let (page, point) = insertionLocation(), let reader else { return }
        do {
            let controller = try PDFSignatureController()
            controller.onInsert = { [weak self] signature in
                guard let self, let mark = PDFMarkup.signature(signature.strokes, centeredAt: point,
                    on: page, style: self.signatureStyle) else { return }
                self.replace(nil, with: mark, on: page)
            }
            controller.present(in: window, usesGlass: reader.documentStore.appConfiguration.layout.usesGlass)
        } catch { present(error) }
    }

    private func imageURL(from sender: NSDraggingInfo) -> URL? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                             .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              urls.count == 1 else { return nil }
        return urls.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard location(at: convert(sender.draggingLocation, from: nil)) != nil, imageURL(from: sender) != nil else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = imageURL(from: sender),
              let (page, center) = location(at: convert(sender.draggingLocation, from: nil)) else { return false }
        guard finishText() else { return false }
        return insertImage(url, on: page, at: center)
    }

    private func present(_ error: Error) {
        if let window { NSAlert(error: error).beginSheetModal(for: window) }
    }
}
