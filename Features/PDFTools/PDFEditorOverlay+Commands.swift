import AppKit
import PDFKit

extension PDFEditorOverlay: NSMenuDelegate {
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let focus = window?.firstResponder as? NSView,
              focus === self || focus === pdfView || focus.isDescendant(of: strip),
              ReaderShortcutsController.shouldHandlePlainShortcut(for: focus) else { return false }
        switch event.keyCode {
        case 53:
            if gesture != nil { gesture = nil; needsDisplay = true }
            else { reader?.endPDFEditing() }
        case 51, 117:
            deleteSelection()
        case 36, 76:
            guard selected?.markupTool == .text else { return false }
            editText()
        case 123...126:
            guard let selected, let page = selected.page, let pdfView else { return false }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let origin = pdfView.convert(selected.bounds.origin, from: page)
            var target = origin
            let delta = step * pdfView.scaleFactor
            switch event.keyCode {
            case 123: target.x -= delta
            case 124: target.x += delta
            case 125: target.y -= pdfView.isFlipped ? -delta : delta
            default: target.y += pdfView.isFlipped ? -delta : delta
            }
            let point = pdfView.convert(target, to: page)
            let rect = CGRect(origin: point, size: selected.bounds.size)
            setBounds(PDFMarkup.fitted(rect, in: page.bounds(for: .cropBox)), for: selected)
        default: return false
        }
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard finishText() else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        menuAnchor = local
        if let (page, point) = location(at: local) { select(mark(on: page, at: point), using: tool) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ title: String, _ action: Selector, _ icon: String) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            return item
        }
        if selected?.markupTool == .text {
            _ = add(L10n.text("Edit Text", "修改文字"), #selector(editText), "pencil")
        }
        if selected?.markupTool != .image {
            _ = add(L10n.text("Style…", "样式…"), #selector(editStyle), "paintpalette")
        }
        if selected != nil { _ = add(L10n.text("Delete", "删除"), #selector(deleteSelection), "trash") }
        menu.addItem(.separator())
        for next in PDFMarkupTool.allCases {
            let item = add(next.label, #selector(useTool(_:)), next.symbol)
            item.representedObject = next
            item.state = next == tool ? .on : .off
        }
        menu.addItem(.separator())
        add(L10n.text("Undo", "撤销"), #selector(undo), "arrow.uturn.backward").isEnabled = reader?.hasUndoableHighlight == true
        add(L10n.text("Redo", "重做"), #selector(redo), "arrow.uturn.forward").isEnabled = reader?.hasRedoableHighlight == true
        _ = add(L10n.text("Finish Editing", "完成编辑"), #selector(done), "checkmark")
        return menu
    }

    func menuDidClose(_ menu: NSMenu) {
        // NSMenu closes before dispatching the chosen action.
        DispatchQueue.main.async { [weak self] in self?.menuAnchor = nil }
    }

    @objc private func editText() {
        guard let selected, let page = selected.page else { return }
        beginText(on: page, at: selected.bounds.origin, editing: selected)
    }

    @objc private func useTool(_ sender: NSMenuItem) {
        guard let next = sender.representedObject as? PDFMarkupTool else { return }
        if next == .text, let point = menuAnchor, let (page, location) = location(at: point) {
            beginText(on: page, at: location)
        } else { choose(next) }
    }

    @objc private func editStyle() { showInspector(from: nil) }
    @objc private func done() { reader?.endPDFEditing() }
}
