import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class PDFPageOrganizer: NSObject {
    enum Command: Int, CaseIterable {
        case rotateLeft, rotateRight, insertBlank, insertPDF, extract, delete, undo, redo, done

        var shortcut: ShortcutCommand {
            switch self {
            case .rotateLeft: .rotatePagesLeft
            case .rotateRight: .rotatePagesRight
            case .insertBlank: .insertBlankPage
            case .insertPDF: .insertPDFPages
            case .extract: .extractPages
            case .delete: .deletePages
            case .undo: .undoLastHighlight
            case .redo: .redoLastHighlight
            case .done: .finishOrganizing
            }
        }

        var label: String { self == .done ? L10n.text("Done", "完成") : shortcut.menuTitle }

        var icon: String {
            switch self {
            case .rotateLeft: "rotate.left"
            case .rotateRight: "rotate.right"
            case .insertBlank: "doc.badge.plus"
            case .insertPDF: "plus.rectangle.on.folder"
            case .extract: "square.and.arrow.up"
            case .delete: "trash"
            case .undo: "arrow.uturn.backward"
            case .redo: "arrow.uturn.forward"
            case .done: "checkmark"
            }
        }
    }

    private weak var reader: ReaderViewController?
    private let sessionID: UUID
    private var grid: OverviewGridView? { reader?.overviewGridView }
    private let label = NSTextField(labelWithString: "")
    private var buttons: [Command: ReaderCardButton] = [:]
    private var anchor: Int
    private var nextSelection: IndexSet?
    let strip: PDFToolStrip
    private(set) var selection: IndexSet

    init(reader: ReaderViewController, sessionID: UUID) {
        self.reader = reader
        self.sessionID = sessionID
        strip = PDFToolStrip(identifier: "pageTools", surface: .organizingToolbar, store: reader.documentStore)
        anchor = reader.overviewGridView.selectedPage
        selection = [anchor]
        super.init()
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.alignment = .center
        strip.add(label)
        for command in Command.allCases {
            if [.rotateLeft, .extract, .undo].contains(command) { strip.divider() }
            buttons[command] = strip.button("page.\(command)", command.shortcut,
                                            pinned: command == .done) { [weak self] _ in
                self?.perform(command)
            }
        }
        buttons[.done]?.emphasized = true
    }

    func prepareForChange(_ mapping: PDFPageMapping) {
        nextSelection = mapping.selection
    }

    func reload(document: PDFDocument) {
        guard reader?.displayedSessionID == sessionID else { grid?.endOrganizing(); return }
        selection = nextSelection ?? selection.intersection(IndexSet(integersIn: 0..<document.pageCount))
        if selection.isEmpty { selection = [0] }
        nextSelection = nil
        anchor = selection.first!
        grid?.select(anchor, center: false)
        refresh()
    }

    func select(_ page: Int, modifiers: NSEvent.ModifierFlags, initial: Bool = false) {
        guard let count = reader?.pdfView.document?.pageCount, (0..<count).contains(page) else { return }
        if modifiers.contains(.shift) {
            let range = IndexSet(integersIn: min(anchor, page)...max(anchor, page))
            selection = modifiers.contains(.command) ? selection.union(range) : range
        } else {
            anchor = page
            if modifiers.contains(.command) {
                if selection.contains(page), !initial { selection.remove(page) } else { selection.insert(page) }
            } else {
                selection = [page]
            }
        }
        grid?.select(page)
        refresh()
    }

    func selectAll() {
        guard let count = reader?.pdfView.document?.pageCount else { return }
        selection = IndexSet(integersIn: 0..<count)
        refresh()
    }

    func refresh() {
        guard let reader, let grid else { return }
        grid.updateSelectionRings()
        label.stringValue = L10n.text("\(selection.count) selected", "已选 \(selection.count) 页")
        for (cmd, button) in buttons { button.isEnabled = isEnabled(cmd) }
        let options = reader.documentStore.appConfiguration.layout.pdfToolbar
        strip.refresh(visible: reader.isFocusedReader && options.isVisible(usingTools: true))
        grid.setToolbarEdge(strip.isHidden ? nil : options.edge)
        grid.needsLayout = true
    }

    func isEnabled(_ command: Command) -> Bool {
        guard let reader, let document = reader.pdfView.document, reader.displayedSessionID == sessionID else { return false }
        switch command {
        case .done: return true
        case .undo: return reader.hasUndoableHighlight
        case .redo: return reader.hasRedoableHighlight
        case .extract: return !selection.isEmpty && document.canExtractPages
        case .rotateLeft, .rotateRight: return !selection.isEmpty && document.canAssemblePages
        case .delete: return !selection.isEmpty && selection.count < document.pageCount && document.canReorderPages
        case .insertBlank, .insertPDF: return !selection.isEmpty && document.canReorderPages
        }
    }

    func shortcutCommand(for event: NSEvent) -> Command? {
        guard let bindings = reader?.documentStore.appConfiguration.shortcuts.bindings else { return nil }
        return Command.allCases.first { bindings[$0.shortcut]?.matches(event: event) == true }
    }

    func menu(at index: Int) -> NSMenu? {
        guard let reader, !reader.documentStore.appConfiguration.commandLayout[.organizerMenu].isEmpty else { return nil }
        if !selection.contains(index) { select(index, modifiers: []) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for command in Command.allCases {
            if [.insertBlank, .extract, .undo, .done].contains(command) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: command.label, action: #selector(invoke(_:)), keyEquivalent: "")
            item.bind(command.shortcut)
            item.tag = command.rawValue
            item.target = self
            item.isEnabled = isEnabled(command)
            if !command.icon.isEmpty { item.image = NSImage(systemSymbolName: command.icon, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        reader.documentStore.appConfiguration.arrange(menu, for: .organizerMenu)
        return menu
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        if let command = Command(rawValue: sender.tag) { perform(command) }
    }

    func perform(_ command: Command) {
        guard isEnabled(command), let reader else { return }
        switch command {
        case .done: reader.setAllPagesOverviewActive(false)
        case .undo: _ = reader.undoLastHighlight()
        case .redo: _ = reader.redoLastHighlight()
        case .rotateLeft, .rotateRight: modify(.rotate(selection, clockwise: command == .rotateRight))
        case .insertBlank: modify(.insertBlank(after: selection.last!))
        case .delete: modify(.delete(selection))
        case .insertPDF: pickDocuments(at: selection.last! + 1)
        case .extract: exportSelection()
        }
    }

    func move(before index: Int) { modify(.move(selection, before: index)) }

    @discardableResult
    private func modify(_ action: PDFPageAction) -> Bool {
        guard let reader, reader.targetSessionID == sessionID, reader.displayedSessionID == sessionID,
              grid?.organizer === self, let document = reader.pdfView.document,
              document === reader.documentStore.loadedPDFDocument(for: sessionID)
        else { return false }
        if action.changesPageTree, document.hasFormFields {
            guard document.canReorderPages else { return false }
            return arrangeFormCopy(document, applying: action)
        }
        do {
            _ = try reader.documentStore.editPages(action, for: sessionID)
            grid?.window?.makeFirstResponder(grid)
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func arrangeFormCopy(_ document: PDFDocument, applying action: PDFPageAction) -> Bool {
        guard let reader, let window = grid?.window, let source = reader.targetSession() else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-pages.pdf"
        PDFFormCopy.configure(panel)
        panel.title = L10n.text("Organize Pages in a Copy", "在副本中整理页面")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            guard reader.pdfView.document === document else { self.present(PDFToolError.staleDocument); return }
            do {
                var sources = [source.url]
                if case .insert(let parts, _) = action { sources += parts.compactMap(\.url) }
                try reader.documentStore.checkPDFOutput(url, sources: sources)
                let data = try FixedPDFService.data(from: document, flattenForm: true)
                guard let copy = PDFDocument(data: data) else { throw PDFToolError.exportFailed }
                if let edit = try PDFPageEdit(action, in: copy, after: nil) {
                    edit.apply(to: copy, undo: false, mapping: edit.mapping(undo: false))
                }
                try PDFPageAssembly.data(for: copy).write(to: url, options: .atomic)
                _ = try reader.documentStore.open(documentAt: url, in: reader.windowID)
            } catch { self.present(error) }
        }
        return true
    }

    @discardableResult
    func insert(_ urls: [URL], at index: Int) -> Bool {
        guard let reader, !urls.isEmpty else { return false }
        do {
            var parts = try urls.map { try reader.documentStore.pdfPart(at: $0) }
            if parts.contains(where: { $0.document.hasFormFields }) {
                guard PDFFormCopy.confirm() else { return false }
                parts = try parts.map { try $0.flatteningForm() }
            }
            return modify(.insert(parts, at: index))
        } catch {
            present(error)
            return false
        }
    }

    private func pickDocuments(at index: Int) {
        guard let window = grid?.window, let document = reader?.pdfView.document else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.text("Insert", "插入")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            guard self.reader?.pdfView.document === document else { self.present(PDFToolError.staleDocument); return }
            self.insert(panel.urls, at: index)
        }
    }

    func extract(to url: URL, flattenForm: Bool = false) throws {
        guard let reader, let source = reader.targetSession(), source.id == sessionID,
              let document = reader.pdfView.document, document === reader.documentStore.loadedPDFDocument(for: sessionID)
        else { throw PDFToolError.staleDocument }
        try reader.documentStore.checkPDFOutput(url)
        let part = try PDFPart(document: document, title: source.title, pages: selection, rewriteText: source.needsFullTextWrite)
        let result = try PDFPageAssembly.compose([flattenForm ? part.flatteningForm() : part])
        try PDFPageAssembly.data(for: result).write(to: url, options: .atomic)
    }

    private func exportSelection() {
        guard let reader, let window = grid?.window, let source = reader.targetSession(),
              let document = reader.pdfView.document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = source.url.deletingPathExtension().lastPathComponent + "-pages.pdf"
        let hasForm = document.hasFormFields
        if hasForm { PDFFormCopy.configure(panel) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            guard self.reader?.pdfView.document === document else { self.present(PDFToolError.staleDocument); return }
            do { try self.extract(to: url, flattenForm: hasForm) } catch { self.present(error) }
        }
    }

    private func present(_ error: Error) {
        if let window = grid?.window { NSAlert(error: error).beginSheetModal(for: window) }
    }
}
