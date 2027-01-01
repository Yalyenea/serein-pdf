import AppKit
import PDFKit

extension PDFEditorOverlay: NSMenuDelegate {
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let focus = window?.firstResponder as? NSView,
              focus === self || focus === pdfView || focus.isDescendant(of: strip),
              ReaderShortcutsController.shouldHandlePlainShortcut(for: focus) else { return false }
        // A configured editing shortcut takes precedence over Return and arrow-key gestures.
        if gesture == nil, let reader, reader.documentStore.appConfiguration.shortcuts.bindings.contains(where: {
            $0.key.shortcutSection == .pdfTools && $0.value.matches(event: event)
        }) { return false }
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
        guard let reader, finishText() else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        menuAnchor = local
        if let (page, point) = location(at: local) { select(mark(on: page, at: point), using: tool) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ command: ShortcutCommand, _ action: Selector, _ icon: String) -> NSMenuItem {
            let item = menu.addItem(withTitle: command.menuTitle, action: action, keyEquivalent: "")
            item.bind(command)
            item.target = self
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            return item
        }
        if selected?.markupTool == .text {
            _ = add(.editPDFText, #selector(editText), "pencil")
        }
        if selected?.markupTool != .image {
            _ = add(.pdfStyle, #selector(editStyle), "paintpalette")
        }
        if selected != nil { _ = add(.deletePDFObject, #selector(deleteSelection), "trash") }
        menu.addItem(.separator())
        for next in PDFMarkupTool.allCases {
            let item = add(next.command, #selector(useTool(_:)), next.symbol)
            item.representedObject = next
            item.state = next == tool ? .on : .off
        }
        menu.addItem(.separator())
        add(.undoLastHighlight, #selector(undo), "arrow.uturn.backward").isEnabled = reader.hasUndoableHighlight
        add(.redoLastHighlight, #selector(redo), "arrow.uturn.forward").isEnabled = reader.hasRedoableHighlight
        _ = add(.finishPDFEditing, #selector(done), "checkmark")
        reader.documentStore.appConfiguration.arrange(menu, for: .editorMenu)
        guard !menu.items.isEmpty else { menuAnchor = nil; return nil }
        return menu
    }

    func menuDidClose(_ menu: NSMenu) {
        // NSMenu closes before dispatching the chosen action.
        DispatchQueue.main.async { [weak self] in self?.menuAnchor = nil }
    }

    @objc func editText() {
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
