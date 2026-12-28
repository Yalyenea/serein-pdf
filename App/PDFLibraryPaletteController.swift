import AppKit

private enum PDFLibraryPaletteTable: String {
    case folders
    case pdfs
}

private enum PDFLibraryFolderScope: Equatable {
    case all
    case root(URL)
    case folder(URL)
}

private struct PDFLibraryFolderRow: Equatable {
    let scope: PDFLibraryFolderScope
    let title: String
    let subtitle: String
}

@MainActor
final class PDFLibraryPaletteController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let panelSize = NSSize(width: 724, height: 462)

    private let onOpenURL: (URL) -> Void
    private let catalogCache = PDFLibraryCatalogCache()
    private var catalog = PDFLibraryCatalog(roots: [], items: [])
    private var selectedLibraryIndex = 0
    private var selectedFolderScope: PDFLibraryFolderScope = .all
    private var folderRows: [PDFLibraryFolderRow] = []
    private var filteredItems: [PDFLibraryItem] = []
    private var isApplyingSelection = false
    private var isLoadingCatalog = false
    private var catalogBuildGeneration: UInt64 = 0
    private var catalogBuildTask: Task<Void, Never>?
    private var libraryFolderURLs: [URL] = []

    private let divider = NSView()
    private let secondaryLabel = NSTextField(labelWithString: "")
    private let libraryMenu = SettingsPopUpButton(valueAlignment: .left)
    private let queryField = PaletteSearchField()
    private let foldersScrollView = NSScrollView()
    private let pdfsScrollView = NSScrollView()
    private let foldersTableView = KeyForwardingTableView()
    private let pdfsTableView = KeyForwardingTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")

    init(onOpenURL: @escaping (URL) -> Void) {
        self.onOpenURL = onOpenURL

        let panel = CompactPalettePanel(size: Self.panelSize, title: L10n.text("PDF Library", "PDF 文档库"))

        super.init(window: panel)
        panel.onKeyEvent = { [weak self] event in
            self?.handlePanelKeyEvent(event) ?? false
        }
        buildInterface(in: panel)
        refreshChromeColors()
        reloadUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(folderURLs: [URL], relativeTo parentWindow: NSWindow?) {
        refreshChromeColors()
        catalogBuildTask?.cancel()
        catalogBuildGeneration &+= 1
        let generation = catalogBuildGeneration
        let normalizedFolderURLs = PDFLibraryCatalogCache.normalizedFolderURLs(folderURLs)
        libraryFolderURLs = normalizedFolderURLs
        if normalizedFolderURLs.isEmpty {
            catalog = PDFLibraryCatalog(roots: [], items: [])
            isLoadingCatalog = false
        } else if let cachedCatalog = catalogCache.cachedCatalog(folderURLs: normalizedFolderURLs) {
            catalog = cachedCatalog
            isLoadingCatalog = false
        } else {
            catalog = PDFLibraryCatalog(roots: [], items: [])
            isLoadingCatalog = true
        }
        queryField.stringValue = ""
        rebuildLibraryMenu()
        reloadUI()
        if let panel = window as? CompactPalettePanel {
            let available = (parentWindow?.screen ?? NSScreen.main)?.visibleFrame.size ?? Self.panelSize
            panel.setContentSize(NSSize(width: min(Self.panelSize.width, available.width - 24),
                                        height: min(Self.panelSize.height, available.height - 24)))
            panel.position(relativeTo: parentWindow)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        focusQueryField()
        NSApp.activate()

        if isLoadingCatalog {
            startCatalogBuild(folderURLs: normalizedFolderURLs, generation: generation)
        }
    }

    func invalidateCatalogCache(folderURLs: [URL]? = nil) {
        catalogBuildTask?.cancel()
        catalogBuildTask = nil
        catalogBuildGeneration &+= 1
        catalogCache.invalidate()
        if let folderURLs {
            libraryFolderURLs = PDFLibraryCatalogCache.normalizedFolderURLs(folderURLs)
        }
        restartCatalogBuildIfVisible()
    }

    private func restartCatalogBuildIfVisible() {
        guard window?.isVisible == true else { return }
        let generation = catalogBuildGeneration
        if libraryFolderURLs.isEmpty {
            catalog = PDFLibraryCatalog(roots: [], items: [])
            isLoadingCatalog = false
            rebuildLibraryMenu()
            reloadUI()
            return
        }
        catalog = PDFLibraryCatalog(roots: [], items: [])
        isLoadingCatalog = true
        rebuildLibraryMenu()
        reloadUI()
        startCatalogBuild(folderURLs: libraryFolderURLs, generation: generation)
    }

    override func close() {
        catalogBuildTask?.cancel()
        catalogBuildTask = nil
        catalogBuildGeneration &+= 1
        isLoadingCatalog = false
        super.close()
    }

    private func startCatalogBuild(folderURLs: [URL], generation: UInt64) {
        catalogBuildTask = Task.detached(priority: .userInitiated) { [weak self] in
            let catalog = PDFLibraryCatalog.build(
                folderURLs: folderURLs,
                shouldCancel: { Task.isCancelled }
            )
            guard Task.isCancelled == false else { return }
            await MainActor.run { [weak self] in
                guard let self,
                      self.catalogBuildGeneration == generation else { return }
                self.catalogBuildTask = nil
                self.catalogCache.store(catalog, folderURLs: folderURLs)
                self.catalog = catalog
                self.isLoadingCatalog = false
                self.rebuildLibraryMenu()
                self.reloadUI()
                self.focusQueryField()
            }
        }
    }

    private func buildInterface(in panel: CompactPalettePanel) {
        let content = panel.surface
        secondaryLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        libraryMenu.target = self
        libraryMenu.action = #selector(libraryDidChange(_:))
        libraryMenu.setAccessibilityLabel(L10n.text("PDF Library", "PDF 文档库"))
        libraryMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        queryField.delegate = self
        divider.wantsLayer = true

        configure(tableView: foldersTableView, identifier: PDFLibraryPaletteTable.folders.rawValue)
        foldersTableView.rowHeight = 32
        foldersTableView.target = self
        foldersTableView.doubleAction = #selector(folderDoubleClicked(_:))
        foldersTableView.onKeyEvent = { [weak self] event in
            self?.handleFolderKeyEvent(event) ?? false
        }

        configure(tableView: pdfsTableView, identifier: PDFLibraryPaletteTable.pdfs.rawValue)
        pdfsTableView.rowHeight = 42
        pdfsTableView.target = self
        pdfsTableView.doubleAction = #selector(openSelectedPDF(_:))
        pdfsTableView.onKeyEvent = { [weak self] event in
            self?.handlePDFKeyEvent(event) ?? false
        }

        configure(scrollView: foldersScrollView, documentView: foldersTableView)
        configure(scrollView: pdfsScrollView, documentView: pdfsTableView)

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingTail
        footer.lineBreakMode = .byTruncatingTail

        for view in [libraryMenu, queryField, divider, foldersScrollView, pdfsScrollView, emptyLabel, secondaryLabel, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            libraryMenu.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            libraryMenu.trailingAnchor.constraint(equalTo: divider.leadingAnchor, constant: -10),
            libraryMenu.centerYAnchor.constraint(equalTo: queryField.centerYAnchor),
            foldersScrollView.widthAnchor.constraint(equalTo: content.widthAnchor, multiplier: 0.31, constant: -14),
            divider.widthAnchor.constraint(equalToConstant: 0.5),
            divider.topAnchor.constraint(equalTo: queryField.topAnchor, constant: 3),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            queryField.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 14),
            queryField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            queryField.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
            foldersScrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 7),
            foldersScrollView.trailingAnchor.constraint(equalTo: divider.leadingAnchor, constant: -7),
            foldersScrollView.topAnchor.constraint(equalTo: pdfsScrollView.topAnchor),
            foldersScrollView.bottomAnchor.constraint(equalTo: pdfsScrollView.bottomAnchor),
            pdfsScrollView.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 7),
            pdfsScrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -7),
            pdfsScrollView.topAnchor.constraint(equalTo: queryField.bottomAnchor, constant: 5),
            pdfsScrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            emptyLabel.centerXAnchor.constraint(equalTo: pdfsScrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: pdfsScrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pdfsScrollView.leadingAnchor, constant: 10),
            secondaryLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            secondaryLabel.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            footer.leadingAnchor.constraint(greaterThanOrEqualTo: queryField.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: queryField.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            footer.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    func refreshChromeColors() {
        guard let window = window as? CompactPalettePanel else { return }
        window.refreshSurface()
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            divider.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.15).cgColor
            secondaryLabel.textColor = NightModeStyle.secondaryTextColor
            libraryMenu.applyTheme(text: NightModeStyle.primaryTextColor, arrow: NightModeStyle.secondaryTextColor,
                                   hover: NightModeStyle.selectedChromeBackgroundColor, hoverText: NightModeStyle.primaryTextColor)
            queryField.refreshTheme(placeholder: L10n.text("Search library PDFs", "搜索文档库 PDF"))
            emptyLabel.textColor = NightModeStyle.secondaryTextColor
            footer.setPaletteHints([("↑↓", L10n.text("Select", "选中")), ("↩", L10n.text("Open", "打开")),
                                    ("Esc", L10n.text("Close", "关闭"))])
            foldersTableView.enumerateAvailableRowViews { rowView, row in
                if let cell = self.foldersTableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? PaletteListRow {
                    self.configure(cell, folder: self.folderRows[row])
                }
                rowView.needsDisplay = true
            }
            pdfsTableView.enumerateAvailableRowViews { rowView, row in
                if let cell = self.pdfsTableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? CompactPaletteRowView {
                    self.configure(cell, item: self.filteredItems[row])
                }
                rowView.needsDisplay = true
            }
        }
    }

    private func configure(tableView: NSTableView, identifier: String) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.allowsEmptySelection = false
        tableView.delegate = self
        tableView.dataSource = self
    }

    private func configure(scrollView: NSScrollView, documentView: NSTableView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
    }

    private func rebuildLibraryMenu() {
        selectedLibraryIndex = 0
        selectedFolderScope = .all
        libraryMenu.removeAllItems()
        libraryMenu.addItem(withTitle: L10n.text("PDF Library", "PDF 文档库"))
        for root in catalog.roots {
            let item = NSMenuItem(title: root.title, action: nil, keyEquivalent: "")
            item.toolTip = root.url.path
            libraryMenu.menu?.addItem(item)
        }
        libraryMenu.selectItem(at: 0)
    }

    private func reloadUI(rebuildFolders: Bool = true) {
        if rebuildFolders {
            folderRows = makeFolderRows()
            if folderRows.contains(where: { $0.scope == selectedFolderScope }) == false {
                selectedFolderScope = .all
            }
        }
        filteredItems = makeFilteredItems()
        secondaryLabel.stringValue = isLoadingCatalog ? L10n.text("Scanning…", "正在扫描…") : L10n.text("\(filteredItems.count) PDFs", "\(filteredItems.count) 个 PDF")
        emptyLabel.stringValue = emptyMessage()
        emptyLabel.isHidden = filteredItems.isEmpty == false
        pdfsScrollView.isHidden = filteredItems.isEmpty

        isApplyingSelection = true
        if rebuildFolders {
            foldersTableView.reloadData()
            selectCurrentFolder()
        }
        pdfsTableView.reloadData()
        selectFirstPDF()
        isApplyingSelection = false
    }

    private func makeFolderRows() -> [PDFLibraryFolderRow] {
        let rootItems = itemsForSelectedLibrary()
        var rows: [PDFLibraryFolderRow] = [
            PDFLibraryFolderRow(scope: .all, title: selectedLibraryIndex == 0 ? L10n.text("All libraries", "所有文档库") : L10n.text("All PDFs", "所有 PDF"), subtitle: String(rootItems.count)),
        ]

        if selectedLibraryIndex == 0 {
            for root in catalog.roots {
                let count = catalog.rootItemCounts[root.url, default: 0]
                rows.append(PDFLibraryFolderRow(scope: .root(root.url), title: root.title, subtitle: String(count)))
            }
        }

        let folders = Dictionary(grouping: rootItems, by: \.folderURL).map { folderURL, items in
            let relativeFolderPath = folderTitle(for: folderURL, items: items)
            return PDFLibraryFolderRow(scope: .folder(folderURL), title: relativeFolderPath, subtitle: String(items.count))
        }
        rows.append(
            contentsOf: folders.sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        )
        return rows
    }

    private func folderTitle(for folderURL: URL, items: [PDFLibraryItem]) -> String {
        guard let firstItem = items.first else { return folderURL.lastPathComponent }
        if selectedLibraryIndex == 0 {
            let rootTitle = catalog.roots.first(where: { $0.url == firstItem.rootURL })?.title ?? firstItem.rootURL.lastPathComponent
            guard firstItem.relativeFolderPath.isEmpty == false else { return rootTitle }
            return rootTitle + "/" + firstItem.relativeFolderPath
        }
        return firstItem.relativeFolderPath.isEmpty ? firstItem.rootURL.lastPathComponent : firstItem.relativeFolderPath
    }

    private func makeFilteredItems() -> [PDFLibraryItem] {
        let scopedItems = itemsForSelectedFolder()
        let query = queryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard query.isEmpty == false else { return scopedItems }
        return scopedItems.filter { item in
            item.searchableText.contains(query)
        }
    }

    private func itemsForSelectedLibrary() -> [PDFLibraryItem] {
        guard selectedLibraryIndex > 0,
              catalog.roots.indices.contains(selectedLibraryIndex - 1) else {
            return catalog.items
        }
        let rootURL = catalog.roots[selectedLibraryIndex - 1].url
        return catalog.items(forRootURL: rootURL)
    }

    private func itemsForSelectedFolder() -> [PDFLibraryItem] {
        let segmentItems = itemsForSelectedLibrary()
        switch selectedFolderScope {
        case .all:
            return segmentItems
        case .root(let rootURL):
            return catalog.items(forRootURL: rootURL)
        case .folder(let folderURL):
            return catalog.items(forFolderURL: folderURL)
        }
    }

    private func emptyMessage() -> String {
        if isLoadingCatalog {
            return L10n.text("Scanning PDF library…", "正在扫描 PDF 文档库…")
        }
        if catalog.roots.isEmpty {
            return L10n.text("No library folders configured.", "尚未设置文档库文件夹。")
        }
        if catalog.items.isEmpty {
            return L10n.text("No PDFs found in library folders.", "文档库文件夹中没有 PDF。")
        }
        return L10n.text("No PDFs match the current filter.", "没有匹配的 PDF。")
    }

    private func selectCurrentFolder() {
        guard let index = folderRows.firstIndex(where: { $0.scope == selectedFolderScope }) else {
            foldersTableView.deselectAll(nil)
            return
        }
        foldersTableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        foldersTableView.scrollRowToVisible(index)
    }

    private func selectFirstPDF() {
        guard filteredItems.isEmpty == false else {
            pdfsTableView.deselectAll(nil)
            return
        }
        let selectedRow = pdfsTableView.selectedRow
        let nextRow = filteredItems.indices.contains(selectedRow) ? selectedRow : 0
        pdfsTableView.selectRowIndexes(IndexSet(integer: nextRow), byExtendingSelection: false)
        pdfsTableView.scrollRowToVisible(nextRow)
    }

    private func focusQueryField() {
        window?.makeFirstResponder(queryField)
        if let editor = window?.fieldEditor(true, for: queryField) as? NSTextView {
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
    }

    private func openSelectedPDFAndClose() {
        let row = pdfsTableView.selectedRow
        guard filteredItems.indices.contains(row) else {
            NSSound.beep()
            return
        }
        let url = filteredItems[row].url
        close()
        onOpenURL(url)
    }

    @objc
    private func libraryDidChange(_ sender: NSPopUpButton) {
        selectedLibraryIndex = sender.indexOfSelectedItem
        selectedFolderScope = .all
        reloadUI()
    }

    @objc
    private func folderDoubleClicked(_ sender: Any?) {
        window?.makeFirstResponder(pdfsTableView)
    }

    @objc
    private func openSelectedPDF(_ sender: Any?) {
        openSelectedPDFAndClose()
    }

    func controlTextDidChange(_ notification: Notification) {
        reloadUI(rebuildFolders: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === queryField, !textView.hasMarkedText() else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            guard filteredItems.isEmpty == false else { return false }
            window?.makeFirstResponder(pdfsTableView)
            return true
        case #selector(NSResponder.moveUp(_:)):
            window?.makeFirstResponder(foldersTableView)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            openSelectedPDFAndClose()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    private func handleFolderKeyEvent(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case 53:
            close()
            return true
        case 36, 76:
            window?.makeFirstResponder(pdfsTableView)
            return true
        default:
            return false
        }
    }

    private func handlePanelKeyEvent(_ event: NSEvent) -> Bool {
        guard (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return false }

        switch Int(event.keyCode) {
        case 53:
            close()
            return true
        case 36, 76:
            openSelectedPDFAndClose()
            return true
        default:
            return false
        }
    }

    private func handlePDFKeyEvent(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case 53:
            close()
            return true
        case 36, 76:
            openSelectedPDFAndClose()
            return true
        default:
            return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === foldersTableView {
            return folderRows.count
        }
        return filteredItems.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ThemedTableRowView.paletteRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === foldersTableView {
            let identifier = NSUserInterfaceItemIdentifier("PDFLibraryFolderCellView")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? PaletteListRow) ?? PaletteListRow()
            cell.identifier = identifier
            configure(cell, folder: folderRows[row])
            return cell
        }
        let identifier = NSUserInterfaceItemIdentifier("PDFLibraryPDFCellView")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? CompactPaletteRowView) ?? CompactPaletteRowView()
        cell.identifier = identifier
        configure(cell, item: filteredItems[row])
        return cell
    }

    private func configure(_ cell: PaletteListRow, folder: PDFLibraryFolderRow) {
        let symbol = switch folder.scope {
        case .all: "square.grid.2x2"
        case .root: "books.vertical"
        case .folder: "folder"
        }
        cell.configure(title: folder.title, subtitle: folder.subtitle, symbol: symbol)
        cell.toolTip = folder.title
    }

    private func configure(_ cell: CompactPaletteRowView, item: PDFLibraryItem) {
        let directory = [item.rootURL.lastPathComponent, item.relativeFolderPath].filter { !$0.isEmpty }.joined(separator: "/")
        cell.configure(title: item.title, detail: directory, tooltip: item.url.path)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard isApplyingSelection == false,
              let tableView = notification.object as? NSTableView,
              tableView === foldersTableView,
              folderRows.indices.contains(tableView.selectedRow) else { return }
        selectedFolderScope = folderRows[tableView.selectedRow].scope
        reloadUI(rebuildFolders: false)
    }
}

#if DEBUG
extension PDFLibraryPaletteController {
    var testingFolderRowTitles: [String] { folderRows.map(\.title) }
    var testingPDFTitles: [String] { filteredItems.map(\.title) }
    var testingIsLoadingCatalog: Bool { isLoadingCatalog }

    func testingSelectSegment(_ index: Int) {
        libraryMenu.selectItem(at: index)
        libraryDidChange(libraryMenu)
    }

    func testingShow(folderURLs: [URL]) {
        show(folderURLs: folderURLs, relativeTo: nil)
    }

    func testingInvalidateCatalogCache(folderURLs: [URL]? = nil) {
        invalidateCatalogCache(folderURLs: folderURLs)
    }

    func testingSetQuery(_ query: String) {
        queryField.stringValue = query
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: queryField))
    }

    func testingWaitForCatalog() async {
        await catalogBuildTask?.value
    }
}
#endif
