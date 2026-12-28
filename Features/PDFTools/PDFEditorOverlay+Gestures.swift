import AppKit
import PDFKit

extension PDFEditorOverlay {
    final class Gesture {
        let page: PDFPage
        let start: CGPoint
        let mark: PDFAnnotation?
        let fixedCorner: CGPoint?
        var points: [CGPoint]
        var preview: CGRect?

        init(page: PDFPage, start: CGPoint, mark: PDFAnnotation? = nil, fixedCorner: CGPoint? = nil) {
            self.page = page
            self.start = start
            self.mark = mark
            self.fixedCorner = fixedCorner
            points = [start]
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard hit === self else { return hit }
        if let scroll = pdfView?.documentView?.enclosingScrollView {
            for scroller in [scroll.verticalScroller, scroll.horizontalScroller].compactMap({ $0 })
                where !scroller.isHiddenOrHasHiddenAncestor && scroller.alphaValue > 0
                && scroller.bounds.contains(scroller.convert(point, from: superview)) { return nil }
        }
        return self
    }

    override func resetCursorRects() {
        let cursor: NSCursor = switch tool {
        case .text: .iBeam
        case .select: .arrow
        default: .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
        if let selected, let page = selected.page {
            addCursorRect(convertFromPage(selected.bounds, page: page), cursor: .openHand)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        pdfView?.documentView?.enclosingScrollView?.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        pdfView?.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) { pdfView?.smartMagnify(with: event) }

    func refreshGeometry() {
        if draft != nil { positionTextView() }
        if gesture != nil || selected != nil {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    func location(at point: CGPoint) -> (PDFPage, CGPoint)? {
        guard let pdfView else { return nil }
        let local = pdfView.convert(point, from: self)
        guard let page = pdfView.page(for: local, nearest: false) else { return nil }
        let pt = pdfView.convert(local, to: page)
        guard page.bounds(for: .cropBox).contains(pt) else { return nil }
        return (page, pt)
    }

    func insertionLocation() -> (PDFPage, CGPoint)? {
        if let menuAnchor, let position = location(at: menuAnchor) { return position }
        guard let pdfView, let page = pdfView.currentPage else { return nil }
        let visible = convertFromPage(page.bounds(for: .cropBox), page: page).intersection(bounds)
        guard !visible.isEmpty else { return nil }
        let center = pdfView.convert(CGPoint(x: visible.midX, y: visible.midY), from: self)
        return (page, pdfView.convert(center, to: page))
    }

    func convertFromPage(_ rect: CGRect, page: PDFPage) -> CGRect {
        guard let pdfView else { return .zero }
        return convert(pdfView.convert(rect, from: page), from: pdfView)
    }

    private func corner(at point: CGPoint) -> (PDFAnnotation, PDFPage, CGPoint)? {
        guard let selected, let page = selected.page, let pdfView else { return nil }
        let box = selected.bounds
        for corner in Self.corners(box) {
            let location = convert(pdfView.convert(corner, from: page), from: pdfView)
            if hypot(point.x - location.x, point.y - location.y) <= 8 {
                return (selected, page, CGPoint(x: 2 * box.midX - corner.x, y: 2 * box.midY - corner.y))
            }
        }
        return nil
    }

    private static func corners(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    func mark(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        page.annotations.reversed().first {
            $0.shouldDisplay && $0.markupTool != nil && !$0.bounds.isEmpty && $0.bounds.insetBy(dx: -2, dy: -2).contains(point)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard finishText() else { return }
        reader?.onFocusRequested?()
        window?.makeFirstResponder(self)
        gesture = nil
        let local = convert(event.locationInWindow, from: nil)
        if let (mark, page, fixed) = corner(at: local) {
            gesture = Gesture(page: page, start: local, mark: mark, fixedCorner: fixed)
            return
        }
        guard let (page, point) = location(at: local) else { select(nil, using: tool); return }
        switch tool {
        case .select:
            let mark = mark(on: page, at: point)
            select(mark)
            guard let mark else { return }
            if event.clickCount == 2, mark.markupTool == .text {
                beginText(on: page, at: point, editing: mark)
            } else { gesture = Gesture(page: page, start: point, mark: mark) }
        case .text:
            let mark = mark(on: page, at: point)
            beginText(on: page, at: point, editing: mark?.markupTool == .text ? mark : nil)
        case .image, .signature: break
        case .rectangle, .ellipse, .arrow, .ink:
            gesture = Gesture(page: page, start: point)
        }
    }

    override func mouseDragged(with event: NSEvent) { updateGesture(event) }

    private func updateGesture(_ event: NSEvent) {
        guard let gesture, let pdfView else { return }
        let page = gesture.page
        let box = page.bounds(for: .cropBox)
        let input = pdfView.convert(pdfView.convert(event.locationInWindow, from: nil), to: page)
        var point = CGPoint(x: min(box.maxX, max(input.x, box.minX)), y: min(box.maxY, max(input.y, box.minY)))
        let start = gesture.start
        if let mark = gesture.mark {
            if let fixed = gesture.fixedCorner {
                let dx = point.x - fixed.x, dy = point.y - fixed.y
                let minimum: CGFloat = 6
                var w = max(minimum, abs(dx)), h = max(minimum, abs(dy))
                if mark.markupTool?.keepsAspect == true || event.modifierFlags.contains(.shift) {
                    let size = mark.bounds.size
                    let scale = max(minimum / min(size.width, size.height), min(w / size.width, h / size.height))
                    w = size.width * scale
                    h = size.height * scale
                }
                let rect = CGRect(x: fixed.x - (dx < 0 ? w : 0), y: fixed.y - (dy < 0 ? h : 0), width: w, height: h)
                gesture.preview = PDFMarkup.fitted(rect, in: box)
            } else {
                let rect = mark.bounds.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
                gesture.preview = PDFMarkup.fitted(rect, in: box)
            }
        } else if tool == .ink {
            if let last = gesture.points.last, hypot(last.x - point.x, last.y - point.y) > 0.5 {
                gesture.points.append(point)
            }
        } else {
            if event.modifierFlags.contains(.shift), tool == .ellipse || tool == .rectangle {
                let side = min(abs(point.x - start.x), abs(point.y - start.y))
                point.x = start.x + (point.x < start.x ? -side : side)
                point.y = start.y + (point.y < start.y ? -side : side)
            }
            gesture.points = [start, point]
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture else { return }
        defer { self.gesture = nil; needsDisplay = true }
        if gesture.mark == nil || gesture.preview != nil { updateGesture(event) }
        if let mark = gesture.mark {
            if let rect = gesture.preview { setBounds(rect, for: mark) }
        } else if let mark = PDFMarkup.drawing(tool, points: gesture.points, in: gesture.page.bounds(for: .cropBox),
                                               style: penStyle) {
            replace(nil, with: mark, on: gesture.page, using: tool == .ink ? .ink : .select)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let draft {
            let rect = draft.scroll.frame.insetBy(dx: -0.75, dy: -0.75)
            let outline = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            NSColor.controlAccentColor.setStroke()
            outline.lineWidth = 1.25
            outline.stroke()
            return
        }
        if let gesture, gesture.mark == nil, let pdfView, let context = NSGraphicsContext.current?.cgContext,
           let mark = PDFMarkup.drawing(tool, points: gesture.points, in: gesture.page.bounds(for: .cropBox), style: penStyle) {
            let page = gesture.page
            func position(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                convert(pdfView.convert(CGPoint(x: x, y: y), from: page), from: pdfView)
            }
            let origin = position(0, 0), x = position(1, 0), y = position(0, 1)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                                   c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y))
            mark.draw(with: .cropBox, in: context)
            context.restoreGState()
        }
        guard let selected, let page = selected.page else { return }
        let rect = convertFromPage(gesture?.preview ?? selected.bounds, page: page)
        let tint = NSColor.controlAccentColor
        let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        if gesture?.preview != nil { tint.withAlphaComponent(0.10).setFill(); path.fill() }
        NSColor.white.withAlphaComponent(0.85).setStroke()
        path.lineWidth = 2.5
        path.stroke()
        tint.setStroke()
        path.lineWidth = 1.2
        path.stroke()
        for point in Self.corners(rect) {
            let handle = NSBezierPath(ovalIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7))
            NSColor.white.setFill()
            handle.fill()
            handle.lineWidth = 1.4
            handle.stroke()
        }
    }
}
