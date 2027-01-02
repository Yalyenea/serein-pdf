import AppKit

/// The split is only a preview until a document is chosen.
final class SplitDocumentPickerView: WorkspacePanelView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let pane = ReaderPane()
    let branchID = UUID()
    let sourceID: UUID
    let direction: ReaderSplitLayout
    var onChoose: ((URL) -> Void)?
    var onCancel: (() -> Void)?

    private let field = NSSearchField()
    private let cell = ThemedSearchFieldCell(textCell: "")
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "")
    private let currentURL: URL
    private let openTitles: [URL: String]
    private var state: RecentFilesPaletteState

    init(source: DocumentSession, direction: ReaderSplitLayout, open: [DocumentSession], recent: [URL]) {
        self.sourceID = source.id
        self.direction = direction
        currentURL = source.url
        let documents = open.filter { !$0.isBlank }
        openTitles = Dictionary(documents.map { ($0.url, $0.title) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<URL>()
        let urls = ([source.url] + documents.map(\.url) + recent).filter { seen.insert($0.standardizedFileURL).inserted }
        state = RecentFilesPaletteState(recentURLs: urls, titles: openTitles)
        super.init(frame: .zero)
        identifier = .init("splitDocumentPicker")
        field.identifier = .init("splitDocumentQuery")
        field.cell = cell
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let column = NSTableColumn(identifier: .init("document"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 42
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(chooseClickedRow)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        empty.font = .systemFont(ofSize: 12)
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        for child in [field, scroll, empty] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        let width = content.widthAnchor.constraint(equalToConstant: 440)
        let height = content.heightAnchor.constraint(equalToConstant: 40 + CGFloat(min(8, urls.count)) * table.rowHeight)
        width.priority = .defaultHigh
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
            content.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -32),
            width, height,
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            field.topAnchor.constraint(equalTo: content.topAnchor),
            field.heightAnchor.constraint(equalToConstant: 30),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 10),
            empty.centerXAnchor.constraint(equalTo: content.centerXAnchor),
        ])
        refreshChromeColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func focus() { window?.makeFirstResponder(field) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    override func refreshChromeColors() {
        super.refreshChromeColors()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let prompt = L10n.text("Choose a document", "选择文档")
            cell.applyTheme(to: field, placeholder: prompt)
            field.setAccessibilityLabel(prompt)
            empty.stringValue = L10n.text("No matching documents", "没有匹配的文档")
            empty.textColor = NightModeStyle.secondaryTextColor
            reload()
        }
    }

    private func reload() {
        table.reloadData()
        empty.isHidden = !state.filteredItems.isEmpty
        selectHighlight()
    }

    private func selectHighlight() {
        guard let index = state.highlightedIndex else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    func controlTextDidChange(_ notification: Notification) {
        state.query = field.stringValue
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            state.moveHighlight(delta: selector == #selector(NSResponder.moveUp(_:)) ? -1 : 1)
            selectHighlight()
        case #selector(NSResponder.insertNewline(_:)):
            if let item = state.highlightedItem { onChoose?(item.url) }
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
        default:
            return false
        }
        return true
    }

    @objc private func chooseClickedRow() {
        guard state.filteredItems.indices.contains(table.clickedRow) else { return }
        onChoose?(state.filteredItems[table.clickedRow].url)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { state.filteredItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = state.filteredItems[row]
        let view = CompactPaletteRowView()
        let status = item.url == currentURL ? L10n.text("Current", "当前")
            : openTitles[item.url] != nil ? L10n.text("Open", "已打开") : L10n.text("Recent", "最近")
        view.configure(title: item.title, detail: item.url.deletingLastPathComponent().path,
                       trailing: status, tooltip: item.url.path)
        return view
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = ThemedTableRowView()
        view.selectionCornerRadius = 6
        view.selectionInsets = NSSize(width: 0, height: 1)
        return view
    }
}
