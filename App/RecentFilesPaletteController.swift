import AppKit

enum RecentFilesPaletteInteractionMode {
    case editingQuery
    case navigatingResults
}

@MainActor
final class RecentFilesPaletteController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let panelWidth: CGFloat = 536
    private static let rowHeight: CGFloat = 32
    private static let maximumVisibleRows = 12

    private let queryPlaceholder: String
    private let emptyItemsMessage: String
    private let emptyQueryMessage: String
    private let onOpenURLs: ([URL]) -> Void
    private let onSplitURL: ((URL, ReaderSplitLayout) -> Void)?
    private var rightSplitShortcut: KeyboardShortcut? = KeyboardShortcut(key: "return", modifiers: [.option])
    private var downSplitShortcut: KeyboardShortcut? = KeyboardShortcut(key: "return", modifiers: [.option, .shift])
    private var state = RecentFilesPaletteState(recentURLs: [])
    private var isApplyingSelection = false
    private var interactionMode: RecentFilesPaletteInteractionMode = .editingQuery
    private var duplicateTitles: Set<String> = []
    private weak var parentWindow: NSWindow?
    nonisolated(unsafe) private var escapeEventMonitor: Any?

    private let queryField = PaletteSearchField()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = KeyForwardingTableView()

    init(
        title: String = L10n.text("Recent Files", "最近文件"),
        queryPlaceholder: String = L10n.text("Filter recent files", "筛选最近文件"),
        emptyItemsMessage: String = L10n.text("No recent files yet.", "尚无最近文件。"),
        emptyQueryMessage: String = L10n.text("No recent files match the current query.", "没有匹配的最近文件。"),
        onSplitURL: ((URL, ReaderSplitLayout) -> Void)? = nil,
        onOpenURLs: @escaping ([URL]) -> Void
    ) {
        self.queryPlaceholder = queryPlaceholder
        self.emptyItemsMessage = emptyItemsMessage
        self.emptyQueryMessage = emptyQueryMessage
        self.onOpenURLs = onOpenURLs
        self.onSplitURL = onSplitURL

        let panel = CompactPalettePanel(size: NSSize(width: Self.panelWidth, height: 120), title: title)

        super.init(window: panel)
        panel.delegate = self
        panel.onKeyEvent = { [weak self] event in
            self?.handlePanelKeyEvent(event) ?? false
        }
        buildInterface(in: panel)
        reloadUI()
        refreshChromeColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(with recentURLs: [URL], relativeTo parentWindow: NSWindow?) {
        self.parentWindow = parentWindow
        state.replaceRecentURLs(recentURLs)
        duplicateTitles = Set(Dictionary(grouping: state.allItems, by: \.title)
            .filter { $0.value.count > 1 }.keys)
        interactionMode = .editingQuery
        queryField.stringValue = ""
        reloadUI()
        refreshChromeColors()
        (window as? CompactPalettePanel)?.position(relativeTo: parentWindow)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        focusQueryField()
        startEscapeEventMonitor()
        NSApp.activate()
    }

    func configureSplitShortcuts(right: KeyboardShortcut?, down: KeyboardShortcut?) {
        rightSplitShortcut = right
        downSplitShortcut = down
        updateFooter()
    }

    deinit {
        if let escapeEventMonitor { NSEvent.removeMonitor(escapeEventMonitor) }
    }

    override func close() {
        stopEscapeEventMonitor()
        super.close()
    }

    func windowWillClose(_ notification: Notification) {
        stopEscapeEventMonitor()
    }

    private func startEscapeEventMonitor() {
        stopEscapeEventMonitor()
        escapeEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.window?.isVisible == true else { return event }
            if event.type != .keyDown {
                // Close when clicking outside the palette (e.g. blank reader area or another window).
                if event.window !== self.window {
                    self.close()
                }
                return event
            }
            guard (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            self.close()
            return nil
        }
    }

    private func stopEscapeEventMonitor() {
        if let escapeEventMonitor {
            NSEvent.removeMonitor(escapeEventMonitor)
            self.escapeEventMonitor = nil
        }
    }

    func refreshChromeColors() {
        guard let window = window as? CompactPalettePanel else { return }
        window.refreshSurface()
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            queryField.refreshTheme(placeholder: queryPlaceholder)
            emptyLabel.textColor = NightModeStyle.secondaryTextColor
            updateFooter()
            for row in 0..<tableView.numberOfRows {
                if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? PaletteListRow {
                    configure(cell, with: state.filteredItems[row])
                }
                tableView.rowView(atRow: row, makeIfNecessary: false)?.needsDisplay = true
            }
        }
    }

    private func buildInterface(in panel: CompactPalettePanel) {
        let contentView = panel.surface
        queryField.delegate = self

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("recent-file"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = Self.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.focusRingType = .none
        tableView.allowsEmptySelection = false
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.action = #selector(openClickedItem(_:))
        tableView.onKeyEvent = { [weak self] event in
            self?.handleResultsKeyEvent(event) ?? false
        }

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = tableView

        contentView.addSubview(queryField)
        contentView.addSubview(scrollView)
        contentView.addSubview(emptyLabel)
        footerLabel.translatesAutoresizingMaskIntoConstraints = false
        footerLabel.font = .systemFont(ofSize: 11)
        footerLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(footerLabel)

        NSLayoutConstraint.activate([
            queryField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            queryField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            queryField.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),

            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 7),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -7),
            scrollView.topAnchor.constraint(equalTo: queryField.bottomAnchor, constant: 5),
            scrollView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),
            footerLabel.heightAnchor.constraint(equalToConstant: 16),
            footerLabel.leadingAnchor.constraint(greaterThanOrEqualTo: queryField.leadingAnchor),
            footerLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            footerLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.trailingAnchor, constant: -20),
        ])
    }

    private func reloadUI() {
        isApplyingSelection = true
        tableView.reloadData()

        if state.filteredItems.isEmpty {
            emptyLabel.stringValue = state.allItems.isEmpty ? emptyItemsMessage : emptyQueryMessage
            emptyLabel.isHidden = false
            scrollView.isHidden = true
        } else {
            emptyLabel.isHidden = true
            scrollView.isHidden = false
        }

        resizePanelToFitResults()
        applyHighlightedSelection()
        updateFooter()
        isApplyingSelection = false
    }

    private func resizePanelToFitResults() {
        guard let window else { return }
        let visibleRows = min(state.filteredItems.count, Self.maximumVisibleRows)
        let listHeight = visibleRows == 0 ? 44 : CGFloat(visibleRows) * Self.rowHeight
        let availableHeight = (parentWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 600
        let height = min(78 + listHeight, availableHeight - 40)
        guard window.contentView?.frame.height != height else { return }
        let top = window.frame.maxY
        window.setContentSize(NSSize(width: Self.panelWidth, height: height))
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: top - window.frame.height))
    }

    private func focusQueryField() {
        interactionMode = .editingQuery
        window?.makeFirstResponder(queryField)
        if let editor = window?.fieldEditor(true, for: queryField) as? NSTextView {
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
    }

    private func focusResults() {
        guard state.filteredItems.isEmpty == false else { return }
        interactionMode = .navigatingResults
        window?.makeFirstResponder(tableView)
    }

    private func applyHighlightedSelection() {
        if let highlightedIndex = state.highlightedIndex {
            tableView.selectRowIndexes(IndexSet(integer: highlightedIndex), byExtendingSelection: false)
            tableView.scrollRowToVisible(highlightedIndex)
        } else {
            tableView.deselectAll(nil)
        }
    }

    private func openTargetsAndClose() {
        let urls = state.openTargets()
        guard urls.isEmpty == false else {
            NSSound.beep()
            return
        }
        close()
        onOpenURLs(urls)
    }

    private func updateFooter() {
        let count = state.openTargets().count
        if onSplitURL != nil, count > 1 {
            footerLabel.stringValue = L10n.text("\(count) files selected · Select one file to open in a split", "已选择 \(count) 个文件 · 选择单个文件以分屏打开")
            footerLabel.textColor = NightModeStyle.secondaryTextColor
            return
        }
        var hints = [("↩", L10n.text("Open", "打开")), (L10n.text("Space", "空格"), L10n.text("Select", "多选"))]
        if onSplitURL != nil, count == 1 {
            if let key = rightSplitShortcut { hints.append((key.displayString, L10n.text("Split right", "向右分屏"))) }
            if let key = downSplitShortcut { hints.append((key.displayString, L10n.text("Split below", "向下分屏"))) }
        } else {
            hints.append(("Esc", L10n.text("Cancel", "取消")))
        }
        footerLabel.setPaletteHints(hints)
    }

    private func handleSplitShortcut(_ event: NSEvent) -> Bool {
        guard let onSplitURL else { return false }
        let layout: ReaderSplitLayout
        if rightSplitShortcut?.matches(event: event) == true { layout = .sideBySide }
        else if downSplitShortcut?.matches(event: event) == true { layout = .stacked }
        else { return false }
        let urls = state.openTargets()
        guard urls.count == 1, let url = urls.first else {
            updateFooter()
            return true
        }
        close()
        onSplitURL(url, layout)
        return true
    }

    @objc
    private func openClickedItem(_ sender: Any?) {
        guard tableView.clickedRow >= 0,
              state.filteredItems.indices.contains(tableView.clickedRow) else { return }
        let url = state.filteredItems[tableView.clickedRow].url
        close()
        onOpenURLs([url])
    }

    private func handleResultsKeyEvent(_ event: NSEvent) -> Bool {
        if handleSplitShortcut(event) { return true }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return false }

        switch Int(event.keyCode) {
        case 53:
            close()
            return true
        case 125:
            state.moveHighlight(delta: 1)
            reloadUI()
            return true
        case 126:
            state.moveHighlight(delta: -1)
            reloadUI()
            return true
        case 36, 76:
            openTargetsAndClose()
            return true
        case 49:
            state.toggleSelectionForHighlightedItem()
            reloadUI()
            return true
        default:
            break
        }

        guard shouldReturnToQueryField(for: event) else { return false }
        forwardEventToQueryField(event)
        return true
    }

    private func handlePanelKeyEvent(_ event: NSEvent) -> Bool {
        guard (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if handleSplitShortcut(event) { return true }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard modifiers.isEmpty else { return false }

        switch Int(event.keyCode) {
        case 53:
            close()
            return true
        case 36, 76:
            openTargetsAndClose()
            return true
        default:
            return false
        }
    }

    private func shouldReturnToQueryField(for event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case 51, 117:
            return true
        default:
            break
        }

        guard let characters = event.charactersIgnoringModifiers, characters.isEmpty == false else {
            return false
        }
        return characters.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) == false }
    }

    private func forwardEventToQueryField(_ event: NSEvent) {
        focusQueryField()
        if let editor = window?.firstResponder as? NSTextView {
            editor.keyDown(with: event)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        interactionMode = .editingQuery
        state.query = queryField.stringValue
        reloadUI()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === queryField, textView.hasMarkedText() == false else { return false }

        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)),
             #selector(NSResponder.moveUp(_:)):
            guard state.filteredItems.isEmpty == false else { return false }
            focusResults()
            reloadUI()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            openTargetsAndClose()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        state.filteredItems.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        Self.rowHeight
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("RecentFilesPaletteRowView")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? PaletteListRow) ?? PaletteListRow()
        cell.identifier = identifier
        configure(cell, with: state.filteredItems[row])
        return cell
    }

    private func configure(_ cell: PaletteListRow, with item: RecentFilesPaletteItem) {
        let marked = state.isSelected(item.url)
        let folder = duplicateTitles.contains(item.title) ? item.url.deletingLastPathComponent().lastPathComponent : ""
        cell.configure(title: item.title, subtitle: folder, symbol: marked ? "checkmark.circle.fill" : "doc", marked: marked)
        cell.toolTip = item.url.path
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ThemedTableRowView.paletteRow()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard isApplyingSelection == false else { return }
        interactionMode = .navigatingResults
        state.setHighlightedIndex(tableView.selectedRow >= 0 ? tableView.selectedRow : nil)
        updateFooter()
    }
}

#if DEBUG
extension RecentFilesPaletteController {
    var testingInteractionMode: RecentFilesPaletteInteractionMode { interactionMode }
    var testingHighlightedIndex: Int? { state.highlightedIndex }
    var testingSelectedURLs: [URL] { state.selectedURLs }
    var testingQuery: String { queryField.stringValue }
    var testingFooter: String { footerLabel.stringValue }
    var testingQueryFieldIsFirstResponder: Bool {
        guard let window else { return false }
        if window.firstResponder === queryField { return true }
        if let editor = window.fieldEditor(false, for: queryField),
           window.firstResponder === editor {
            return true
        }
        return false
    }
    var testingResultsTableIsFirstResponder: Bool {
        window?.firstResponder === tableView
    }

    func testingSetQuery(_ query: String) {
        queryField.stringValue = query
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: queryField))
    }

    func testingHandleQueryCommand(_ commandSelector: Selector) -> Bool {
        control(queryField, textView: window?.firstResponder as? NSTextView ?? NSTextView(), doCommandBy: commandSelector)
    }

    func testingHandleResultsKeyEvent(_ event: NSEvent) -> Bool {
        handleResultsKeyEvent(event)
    }

    func testingHandlePanelKeyEvent(_ event: NSEvent) -> Bool {
        handlePanelKeyEvent(event)
    }
}
#endif
