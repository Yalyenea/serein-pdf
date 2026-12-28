import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class PDFMergeController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    struct Entry {
        var part: PDFPart
        var range = ""
        var error: String?

        mutating func editRange(_ text: String) {
            range = text
            do {
                try part.selectPages(text)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private let store: DocumentStore
    private let windowID: UUID
    private(set) var entries: [Entry] = []
    private var previewPage = 0
    private var previewTicket: PDFThumbnailRequest?
    private let previewQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private static let rowType = NSPasteboard.PasteboardType("local.yfff.Serein.merge-row")
    private let surface = GlassSurfaceView()
    private let table = KeyForwardingTableView()
    private let preview = NSImageView()
    private let counter = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let range = NSTextField()
    private let empty = NSTextField(labelWithString: L10n.text("Drop PDFs here", "拖入 PDF"))
    private let merge = NSButton()
    private let remove = ReaderCardButton()
    private let up = ReaderCardButton()
    private let down = ReaderCardButton()
    private let previous = ReaderCardButton()
    private let next = ReaderCardButton()

    static func present(in parent: NSWindow, store: DocumentStore, windowID: UUID) {
        guard parent.attachedSheet == nil else { return }
        guard (parent.windowController as? MainWindowController)?.finishPDFText() != false else { return }
        do {
            let controller = try PDFMergeController(store: store, windowID: windowID)
            controller.preferredContentSize = NSSize(width: min(626, max(524, parent.frame.width - 24)),
                                                     height: min(416, max(300, parent.frame.height - 60)))
            controller.loadViewIfNeeded()
            let panel = CompactPalettePanel(size: controller.preferredContentSize, title: ShortcutCommand.mergePDFs.menuTitle,
                                            surface: controller.surface)
            panel.contentViewController = controller
            panel.setContentSize(controller.preferredContentSize)
            panel.onKeyEvent = { [weak controller] event in
                guard event.keyCode == 53 else { return false }
                controller?.cancelOperation(nil)
                return true
            }
            panel.isMovableByWindowBackground = false
            panel.level = parent.level
            panel.appearance = parent.effectiveAppearance
            parent.beginSheet(panel) { _ in panel.orderOut(nil) }
            controller.refreshTheme()
            panel.makeFirstResponder(controller.table)
        } catch {
            NSAlert(error: error).beginSheetModal(for: parent)
        }
    }

    init(store: DocumentStore, windowID: UUID) throws {
        self.store = store
        self.windowID = windowID
        super.init(nibName: nil, bundle: nil)
        let ids = store.selectedPDFSessionIDs(in: windowID)
        let activeTab = store.activeSessionID(in: windowID).flatMap {
            store.publicSessionID(forDisplayedSessionID: $0, in: windowID)
        }
        do {
            entries = try ids.compactMap { store.session(for: $0)?.url }.map { Entry(part: try store.pdfPart(at: $0)) }
        } catch PDFToolError.restricted where ids.count == 1 && ids.first == activeTab {
            // Opening the utility implicitly includes the active tab. An
            // explicit selection must never be silently shortened.
            entries = []
        }
        preferredContentSize = NSSize(width: 626, height: 416)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        surface.frame.size = preferredContentSize
        view = surface
        surface.identifier = .init("pdfMerge")
        let title = NSTextField(labelWithString: L10n.text("Merge PDFs", "合并 PDF"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        let add = ReaderCardButton()
        let open = ReaderCardButton()
        configure(add, "plus", L10n.text("Add PDFs…", "添加 PDF…"), #selector(browse))
        configure(open, "square.stack", L10n.text("Add Open PDFs", "添加已打开的 PDF"), #selector(selectOpen(_:)))
        configure(remove, "minus", L10n.text("Remove from List", "从列表移除"), #selector(removeSelection))
        configure(up, "arrow.up", L10n.text("Move Up", "上移"), #selector(raiseEntry))
        configure(down, "arrow.down", L10n.text("Move Down", "下移"), #selector(lowerEntry))
        configure(previous, "chevron.left", L10n.text("Previous Page", "上一页"), #selector(previousPage))
        configure(next, "chevron.right", L10n.text("Next Page", "下一页"), #selector(nextPage))
        add.title = L10n.text("Add", "添加")
        add.imagePosition = .imageLeading
        open.title = L10n.text("Open Tabs", "已打开")
        open.imagePosition = .imageLeading
        let header = NSStackView(views: [title, NSView(), up, down, remove, open, add])
        header.spacing = 5

        table.identifier = .init("mergeDocuments")
        let column = NSTableColumn(identifier: .init("document"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.rowHeight = 48
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.delegate = self
        table.dataSource = self
        table.registerForDraggedTypes([Self.rowType, .fileURL])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.onKeyEvent = { [weak self] event in
            guard event.keyCode == 51 || event.keyCode == 117 else { return false }
            self?.removeSelection()
            return true
        }
        table.setAccessibilityLabel(L10n.text("PDF order", "合并顺序"))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 9
        scroll.layer?.masksToBounds = true
        scroll.identifier = .init("mergeList")
        SettingsChrome.setTextStyle(.secondary, for: empty)
        SettingsChrome.setTextStyle(.secondary, for: summary)
        summary.font = .systemFont(ofSize: 12)
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        preview.identifier = .init("mergePreview")
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        preview.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        counter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        counter.alignment = .center
        let pager = NSStackView(views: [previous, counter, next])
        pager.spacing = 4
        range.identifier = .init("mergePageRange")
        range.font = .systemFont(ofSize: 12)
        range.placeholderString = L10n.text("All pages", "全部页面")
        range.toolTip = L10n.text("Page range, e.g. 1–3, 5", "页码范围，例如 1–3, 5")
        range.setAccessibilityLabel(range.toolTip)
        range.focusRingType = .none
        range.delegate = self
        let rangeTitle = NSTextField(labelWithString: L10n.text("Pages", "页码"))
        rangeTitle.font = .systemFont(ofSize: 12)
        let rangeRow = NSStackView(views: [rangeTitle, range])
        let cancel = NSButton(title: L10n.text("Cancel", "取消"), target: self, action: #selector(cancelOperation(_:)))
        cancel.keyEquivalent = "\u{1b}"
        merge.identifier = .init("mergeAndSave")
        merge.bezelStyle = .rounded
        merge.title = L10n.text("Merge…", "合并…")
        merge.target = self
        merge.action = #selector(save)
        merge.keyEquivalent = "\r"
        let footer = NSStackView(views: [summary, NSView(), cancel, merge])
        [cancel, merge].forEach { $0.setContentCompressionResistancePriority(.required, for: .horizontal) }
        for child in [header, scroll, empty, preview, pager, rangeRow, footer] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(child)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 18),
            header.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            header.topAnchor.constraint(equalTo: surface.topAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: preview.leadingAnchor, constant: -14),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -16),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            preview.topAnchor.constraint(equalTo: scroll.topAnchor),
            preview.widthAnchor.constraint(equalToConstant: 188),
            preview.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            pager.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 6),
            pager.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            counter.widthAnchor.constraint(equalToConstant: 86),
            rangeRow.topAnchor.constraint(equalTo: pager.bottomAnchor, constant: 8),
            rangeRow.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            range.widthAnchor.constraint(equalToConstant: 125),
            rangeRow.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -14),
        ])
        refreshTheme()
        reload(select: 0)
    }

    private func configure(_ button: ReaderCardButton, _ icon: String, _ title: String, _ action: Selector) {
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        button.imagePosition = .imageOnly
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.target = self
        button.action = action
    }

    func refreshTheme() {
        if let panel = surface.window, let parent = panel.sheetParent { panel.appearance = parent.effectiveAppearance }
        surface.applyGlass(store.appConfiguration.layout.usesGlass, radius: 14)
        SettingsChrome.apply(to: surface)
        preview.contentFilters = NightModeStyle.makePDFContentFilters(for: surface.effectiveAppearance)
        table.reloadData()
        surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            table.enclosingScrollView?.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.05).cgColor
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ThemedTableRowView.paletteRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let cell = CompactPaletteRowView()
        let part = entry.part
        let start = entries.prefix(row).reduce(1) { $0 + $1.part.pages.count }
        let end = start + part.pages.count - 1
        let output = end == start ? "\(start)" : "\(start)–\(end)"
        let count = part.document.pageCount
        var detail = part.rangeLabel.isEmpty
            ? L10n.text("All \(count) pages", "全部 \(count) 页")
            : L10n.text("Pages \(part.rangeLabel) of \(count)", "第 \(part.rangeLabel) 页 · 共 \(count) 页")
        if entries.contains(where: { $0.part.title == part.title && $0.part.url != part.url }),
           let folder = part.url?.deletingLastPathComponent().lastPathComponent {
            detail = folder + "   ·   " + detail
        }
        surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            cell.configure(title: "\(row + 1)    \(part.title)", detail: entry.error ?? detail,
                           trailing: entry.error == nil ? "→  " + output : "!", tooltip: part.url?.path)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { syncSelection() }

    private func syncSelection() {
        let row = table.selectedRow
        let hasSelection = entries.indices.contains(row)
        range.isEnabled = hasSelection
        up.isEnabled = hasSelection && row > 0
        down.isEnabled = hasSelection && row + 1 < entries.count
        remove.isEnabled = hasSelection
        range.stringValue = hasSelection ? entries[row].range : ""
        previewPage = hasSelection ? entries[row].part.pages.first ?? 0 : 0
        updatePreview()
        updateSummary()
    }

    private func updatePreview(afterTyping: Bool = false) {
        previewTicket?.cancel()
        previewTicket = nil
        preview.image = nil
        guard entries.indices.contains(table.selectedRow) else {
            previous.isEnabled = false
            next.isEnabled = false
            counter.stringValue = ""
            return
        }
        let document = entries[table.selectedRow].part.document
        previous.isEnabled = previewPage > 0
        next.isEnabled = previewPage + 1 < document.pageCount
        counter.stringValue = "\(previewPage + 1) / \(document.pageCount)"
        let ticket = PDFThumbnailRequest(document: document, pageIndex: previewPage,
                                         pixelSize: NSSize(width: 380, height: 490))
        previewTicket = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + (afterTyping ? 0.12 : 0)) { [weak self, weak ticket] in
            guard let self, let ticket, self.previewTicket === ticket else { return }
            ticket.enqueue(on: self.previewQueue) { [weak self] ticket in
                guard let self, self.previewTicket === ticket else { return }
                self.preview.image = ticket.takeResult()
                self.previewTicket = nil
            }
        }
    }

    private func updateSummary() {
        let error = entries.compactMap(\.error).first
        let count = entries.reduce(0) { $0 + $1.part.pages.count }
        merge.isEnabled = entries.count >= 2 && error == nil
        summary.stringValue = error ?? L10n.text("\(entries.count) PDFs · \(count) pages",
                                                "\(entries.count) 份 PDF · \(count) 页")
        summary.toolTip = error
        SettingsChrome.setTextStyle(error == nil ? .secondary : .error, for: summary)
    }

    func controlTextDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard entries.indices.contains(row) else { return }
        entries[row].editRange(range.stringValue)
        table.reloadData(forRowIndexes: IndexSet(integersIn: row..<entries.count), columnIndexes: [0])
        updateSummary()
        if let page = entries[row].part.pages.first, previewPage != page {
            previewPage = page
            updatePreview(afterTyping: true)
        }
    }

    private func reload(select index: Int) {
        table.reloadData()
        empty.isHidden = !entries.isEmpty
        if !entries.isEmpty {
            let row = min(max(index, 0), entries.count - 1)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        syncSelection()
    }

    func add(_ urls: [URL], at index: Int) throws {
        let additions = try urls.map { Entry(part: try store.pdfPart(at: $0)) }
        guard !additions.isEmpty, (0...entries.count).contains(index) else { return }
        entries.insert(contentsOf: additions, at: index)
        reload(select: index)
    }

    @objc private func previousPage() { previewPage -= 1; updatePreview() }
    @objc private func nextPage() { previewPage += 1; updatePreview() }

    @objc private func browse() {
        guard let window = view.window else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.pdf]
        picker.allowsMultipleSelection = true
        picker.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.insert(picker.urls, at: self.entries.count)
        }
    }

    @objc private func selectOpen(_ sender: NSButton) {
        let menu = NSMenu()
        for session in store.sessions(in: windowID) where !session.isBlank {
            let item = NSMenuItem(title: session.title, action: #selector(addOpen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session.url
            item.toolTip = session.url.path
            item.state = entries.contains { $0.part.url == session.url } ? .on : .off
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: L10n.text("No open PDFs", "没有打开的 PDF"), action: nil, keyEquivalent: "")
        }
        menu.popUp(positioning: nil, at: .init(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func addOpen(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { insert([url], at: entries.count) }
    }

    private func insert(_ urls: [URL], at row: Int) {
        do { try add(urls, at: row) } catch { showError(error) }
    }

    @objc func removeSelection() {
        let row = table.selectedRow
        guard entries.indices.contains(row) else { return }
        entries.remove(at: row)
        reload(select: row)
    }

    @objc private func raiseEntry() { move(from: table.selectedRow, before: table.selectedRow - 1) }
    @objc private func lowerEntry() { move(from: table.selectedRow, before: table.selectedRow + 2) }

    func move(from source: Int, before index: Int) {
        guard entries.indices.contains(source), (0...entries.count).contains(index) else { return }
        let target = index > source ? index - 1 : index
        guard target != source else { return }
        let entry = entries.remove(at: source)
        entries.insert(entry, at: target)
        reload(select: target)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        table.setDropRow(row, dropOperation: .above)
        if info.draggingSource as? NSTableView === table { return .move }
        return Self.pdfURLs(from: info.draggingPasteboard).isEmpty ? [] : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if info.draggingSource as? NSTableView === table,
           let value = info.draggingPasteboard.string(forType: Self.rowType), let index = Int(value) {
            move(from: index, before: row)
            return true
        }
        let urls = Self.pdfURLs(from: info.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        insert(urls, at: row)
        return true
    }

    static func pdfURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                              .urlReadingContentsConformToTypes: [UTType.pdf.identifier]]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    override func viewWillDisappear() {
        previewTicket?.cancel()
        previewTicket = nil
        super.viewWillDisappear()
    }

    override func cancelOperation(_ sender: Any?) {
        if let sheet = view.window { sheet.sheetParent?.endSheet(sheet, returnCode: .cancel) }
    }

    func write(to url: URL, flattenForms: Bool = false) throws {
        guard entries.count >= 2, entries.allSatisfy({ $0.error == nil }) else { throw PDFToolError.emptySelection }
        let parts = entries.map(\.part)
        try store.checkPDFOutput(url, sources: parts.compactMap(\.url))
        let document = try PDFPageAssembly.compose(flattenForms ? parts.map { try $0.flatteningForm() } : parts)
        try PDFPageAssembly.data(for: document).write(to: url, options: .atomic)
    }

    @objc private func save() {
        guard let sheet = view.window, let parent = sheet.sheetParent else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = L10n.text("Merged.pdf", "合并文档.pdf")
        let hasForms = entries.contains { $0.part.document.hasFormFields }
        if hasForms { PDFFormCopy.configure(panel) }
        panel.beginSheetModal(for: sheet) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try self.write(to: url, flattenForms: hasForms)
                parent.endSheet(sheet)
                _ = try self.store.open(documentAt: url, in: self.windowID)
            } catch {
                NSAlert(error: error).beginSheetModal(for: sheet.sheetParent == nil ? parent : sheet)
            }
        }
    }

    private func showError(_ error: Error) {
        if let window = view.window { NSAlert(error: error).beginSheetModal(for: window) }
    }
}
