import AppKit
import PDFKit

extension Notification.Name {
    static let pdfTextEditingDidChange = Notification.Name("Serein.pdfTextEditingDidChange")
}

extension PDFEditorOverlay: NSTextViewDelegate {
    struct TextDraft {
        let view: NSTextView
        let scroll: NSScrollView
        var fittedFont: NSFont
        let page: PDFPage
        let anchor: CGPoint
        let original: PDFAnnotation?
        let style: PDFMarkupStyle
    }

    func beginText(on page: PDFPage, at point: CGPoint, editing mark: PDFAnnotation? = nil) {
        guard finishText() else { return }
        let style = mark.map(PDFMarkupStyle.init(mark:)) ?? textStyle
        let anchor = mark.map { page.textAnchor(for: $0.bounds) } ?? point
        let field = NSTextView()
        field.identifier = .init("pdfText")
        field.setAccessibilityLabel(L10n.text("Text on PDF", "PDF 文字"))
        field.toolTip = L10n.text("Return to apply, Shift-Return for a new line, Esc to cancel",
                                  "回车确认，⇧ 回车换行，Esc 取消")
        field.isRichText = false
        field.allowsUndo = true
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.heightTracksTextView = false
        field.textContainer?.lineFragmentPadding = 0
        let scroll = NSScrollView()
        scroll.documentView = field
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 5
        scroll.layer?.masksToBounds = true
        field.string = mark?.contents ?? ""
        field.delegate = self
        draft = TextDraft(view: field, scroll: scroll, fittedFont: style.font,
                          page: page, anchor: anchor, original: mark, style: style)
        addSubview(scroll)
        positionTextView()
        select(mark, using: .text)
        window?.makeFirstResponder(field)
        field.selectAll(nil)
        notifyTextEditingChanged()
    }

    private func notifyTextEditingChanged() {
        // AppKit routes shortcuts through the cached enabled state of the
        // File menu even before the draft has created a PDF annotation.
        NotificationCenter.default.post(name: .pdfTextEditingDidChange, object: reader?.documentStore)
    }

    private var textEditingArea: CGRect {
        guard let reader else { return bounds }
        let status = reader.pdfContainerView.statusBar
        let controls = (window?.windowController as? MainWindowController)?.topControlsInset(for: reader.view) ?? 0
        var left = bounds.minX, right = bounds.maxX
        var bottom = status.isHidden ? bounds.minY : status.frame.maxY
        var top = bounds.maxY - controls
        if !strip.isHidden {
            let frame = convert(strip.bounds, from: strip)
            switch reader.documentStore.appConfiguration.layout.pdfToolbar.edge {
            case .left: left = frame.maxX
            case .right: right = frame.minX
            case .bottom: bottom = max(bottom, frame.maxY)
            case .top: top = min(top, frame.minY)
            }
        }
        return CGRect(x: left + 6, y: bottom + 6, width: max(0, right - left - 12), height: max(0, top - bottom - 12))
    }

    func positionTextView() {
        guard let draft, let pdfView, draft.page.document === pdfView.document else { return }
        let field = draft.view
        let scale = pdfView.scaleFactor
        let area = textEditingArea
        guard area.width > 0, area.height > 0 else { return }
        let font = NSFontManager.shared.convert(draft.fittedFont, toSize: max(9, draft.fittedFont.pointSize * scale))
        if field.font != font { field.font = font }
        let padding = max(4, 5 * scale)
        field.textContainerInset = CGSize(width: padding, height: padding)
        let available = max(1, min(area.width, draft.page.displayedCropBox.width * scale) - 2 * padding - 4)
        let content = (field.string + " ") as NSString
        let size = content.boundingRect(with: CGSize(width: available, height: .greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).size
        let anchor = convert(pdfView.convert(draft.anchor, from: draft.page), from: pdfView)
        let width = min(area.width, max(158, ceil(size.width + 2 * padding + 6)))
        let contentHeight = ceil(size.height + 2 * padding + 3)
        let height = min(area.height, contentHeight)
        let box = CGRect(x: anchor.x, y: anchor.y - height, width: width, height: height)
        let previous = draft.scroll.frame
        draft.scroll.frame = PDFMarkup.fitted(box, in: area)
        if draft.scroll.frame != previous {
            setNeedsDisplay(previous.union(draft.scroll.frame).insetBy(dx: -3, dy: -3))
        }
        field.setFrameSize(CGSize(width: draft.scroll.contentSize.width, height: contentHeight))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            field.backgroundColor = NightModeStyle.readerBackdropColor
            field.textColor = NightModeStyle.primaryTextColor
            field.insertionPointColor = NightModeStyle.primaryTextColor
        }
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        guard let draft, draft.view === textView, let replacementString else { return true }
        let candidate = (textView.string as NSString).replacingCharacters(in: range, with: replacementString)
        let crop = draft.page.displayedCropBox
        let layout = PDFMarkup.textLayout(candidate, font: draft.style.font, in: crop)
        guard replacementString.isEmpty || (layout.size.width <= crop.width && layout.size.height <= crop.height) else {
            reader?.showSwitchTitleToast(L10n.text("Too much text for one page. Add it in sections.", "一页放不下，请分段添加。"))
            return false
        }
        self.draft?.fittedFont = layout.font
        return true
    }

    func textDidChange(_ notification: Notification) {
        positionTextView()
        if let field = draft?.view { field.scrollRangeToVisible(field.selectedRange()) }
    }

    func textDidEndEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextView, field === draft?.view { finishText() }
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard textView === draft?.view else { return false }
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): finishText(cancel: true)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            if NSApp.currentEvent?.modifierFlags.intersection([.shift, .option]).isEmpty == false {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            guard finishText() else { return true }
        default: return false
        }
        window?.makeFirstResponder(self)
        return true
    }

    @discardableResult
    func finishText(cancel: Bool = false) -> Bool {
        guard let draft else { return true }
        let string = draft.view.string
        self.draft = nil
        draft.view.delegate = nil
        if !cancel, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, string != draft.original?.contents {
            let mark = PDFMarkup.text(string, at: draft.anchor, on: draft.page, style: draft.style)
            guard replace(draft.original, with: mark, on: draft.page) else {
                self.draft = draft
                draft.view.delegate = self
                return false
            }
            if let size = mark.font?.pointSize, size < draft.style.font.pointSize {
                reader?.showSwitchTitleToast(L10n.text("Text fitted at \(Int(size)) pt", "已适配页面，字号为 \(Int(size)) 磅"))
            }
        } else {
            select(draft.original)
        }
        draft.scroll.removeFromSuperview()
        notifyTextEditingChanged()
        return true
    }
}
