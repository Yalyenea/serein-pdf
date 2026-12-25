import AppKit

final class TabOverflowPickerController: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onChoose: ((UUID, NSEvent.ModifierFlags) -> Void)?
    var onDismiss: (() -> Void)?

    private let panel = WorkspacePanelView()
    private let field = NSSearchField()
    private let cell = ThemedSearchFieldCell(textCell: "")
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "")
    private var fingerprint: TabsFingerprint?
    private var matches: [TabsFingerprint.Item] = []

    override func loadView() {
        view = panel
        panel.apply(.compact)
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

        let column = NSTableColumn(identifier: .init("tab"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 28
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
        for child in [field, scroll, empty] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
        }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 6),
            field.heightAnchor.constraint(equalToConstant: 28),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -6),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 6),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        refreshChromeColors()
        view.window?.makeFirstResponder(field)
    }

    func refreshChromeColors() {
        panel.refreshChromeColors()
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            let prompt = L10n.text("Search tabs", "搜索标签页")
            cell.applyTheme(to: field, placeholder: prompt)
            field.setAccessibilityLabel(prompt)
            empty.stringValue = L10n.text("No matching tabs", "没有匹配的标签页")
            empty.textColor = NightModeStyle.secondaryTextColor
            let selected = table.selectedRow
            table.reloadData()
            select(selected)
        }
    }

    func update(_ fingerprint: TabsFingerprint) {
        self.fingerprint = fingerprint
        loadViewIfNeeded()
        preferredContentSize = NSSize(width: 300, height: 44 + CGFloat(min(10, fingerprint.items.count)) * table.rowHeight)
        view.setFrameSize(preferredContentSize)
        filter()
    }

    private func filter() {
        guard let fingerprint else { return }
        let query = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = fingerprint.items.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        table.reloadData()
        empty.isHidden = !matches.isEmpty
        select(matches.firstIndex { $0.id == fingerprint.activeSessionID } ?? 0)
    }

    private func select(_ index: Int) {
        guard matches.indices.contains(index) else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
            select(table.selectedRow - 1)
        case #selector(NSResponder.moveDown(_:)):
            select(table.selectedRow + 1)
        case #selector(NSResponder.insertNewline(_:)):
            choose(table.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            onDismiss?()
        default:
            return false
        }
        return true
    }

    @objc private func chooseClickedRow() { choose(table.clickedRow) }

    private func choose(_ index: Int) {
        guard matches.indices.contains(index) else { return }
        onChoose?(matches[index].id, NSApp.currentEvent?.modifierFlags ?? [])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = matches[row]
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 13, weight: item.id == fingerprint?.activeSessionID ? .semibold : .regular)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        panel.effectiveAppearance.performAsCurrentDrawingAppearance { title.textColor = NightModeStyle.primaryTextColor }
        let numbers = PaneNumberLabel(labelWithString: "")
        numbers.configure(fingerprint?.paneNumbers[item.id] ?? [], focused: fingerprint?.focusedNumber)
        let stack = NSStackView(views: [title, numbers])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.toolTip = item.title
        return stack
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = ThemedTableRowView()
        view.selectionCornerRadius = 6
        view.selectionInsets = NSSize(width: 0, height: 1)
        return view
    }
}
