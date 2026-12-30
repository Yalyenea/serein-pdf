import AppKit
import PDFKit

extension ReaderPDFView {
    typealias TextPoint = (page: PDFPage, point: CGPoint)

    func selectFormula(at point: CGPoint, on page: PDFPage) -> PDFSelection? {
        guard let document, page.document === document,
              let layout = mathPages.layoutForHitTesting(page), let slice = layout.formula(at: point),
              let parsed = mathPages.forInteraction(page) else { return nil }
        let selection = MathPDFSelection(document: document)
        return selection.append(slice, of: parsed, on: page) ? selection : nil
    }

    func geometricSelection(from start: TextPoint, to end: TextPoint) -> PDFSelection? {
        guard let document, start.page.document === document, end.page.document === document,
              let a = mathPages.forInteraction(start.page) else { return nil }
        let selection = MathPDFSelection(document: document)
        if start.page === end.page {
            guard a.layout.improvesSelection, let slice = a.layout.slice(from: start.point, to: end.point),
                  selection.append(slice, of: a, on: start.page) else { return nil }
        } else {
            guard let b = mathPages.forInteraction(end.page), a.layout.improvesSelection || b.layout.improvesSelection else {
                return nil
            }
            let first = document.index(for: start.page), last = document.index(for: end.page)
            let forward = first < last
            let (head, tail) = forward ? (a, b) : (b, a)
            let (from, to) = forward ? (start, end) : (end, start)
            guard let leading = head.layout.slice(from: from.point, to: nil),
                  let trailing = tail.layout.slice(from: nil, to: to.point),
                  selection.append(leading, of: head, on: from.page) else { return nil }
            selection.appendPages((min(first, last) + 1)..<max(first, last), in: document,
                                  reusing: currentSelection as? MathPDFSelection)
            guard selection.append(trailing, of: tail, on: to.page) else { return nil }
        }
        return selection
    }

    @objc func refreshTextSelection() {
        guard let selection = currentSelection as? MathPDFSelection, let documentView, window != nil else {
            selectionOverlay?.removeFromSuperview()
            selectionOverlay = nil
            return
        }
        if selectionOverlay?.superview !== documentView {
            selectionOverlay?.removeFromSuperview()
            let overlay = ReaderSelectionOverlay(frame: .zero)
            overlay.wantsLayer = true
            documentView.addSubview(overlay)
            selectionOverlay = overlay
        }
        selectionOverlay?.update(in: self, selection: selection)
    }
}

/// One non-interactive path avoids painting overlapping parts of a fraction twice.
/// It scrolls with the document. No bitmap is allocated for the whole document.
final class ReaderSelectionOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func makeBackingLayer() -> CALayer { CAShapeLayer() }
    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayer()
    }

    func update(in view: PDFView, selection: MathPDFSelection) {
        guard let shape = layer as? CAShapeLayer, let host = superview else { return }
        let rects = view.visiblePages.flatMap { page in
            selection.rects(on: page).map { host.convert(view.convert($0, from: page), from: view) }
        }
        let ink = rects.reduce(CGRect.null) { $0.union($1) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = ink.isNull ? .zero : ink.integral
        let path = CGMutablePath()
        for rect in rects { path.addRect(convert(rect, from: host)) }
        // PDFKit can install the overlay between AppKit display passes.
        // CAShapeLayer defaults to opaque black until its color is resolved.
        updateLayer()
        shape.path = path
        CATransaction.commit()
    }

    override func updateLayer() {
        guard let shape = layer as? CAShapeLayer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        }
    }
}
