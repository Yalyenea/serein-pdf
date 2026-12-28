import AppKit

final class TabOverflowPickerController: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onChoose: ((UUID, NSEvent.ModifierFlags) -> Void)?
    var onDismiss: (() -> Void)?
    var onMerge: (() -> Void)?

    let panel = GlassSurfaceView()
    private let field = PaletteSearchField()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "")
    private let merge = ReaderCardButton()
    private var listBottom: NSLayoutConstraint!
    private var fingerprint: TabsFingerprint?
    private var matches: [TabsFingerprint.Item] = []

    override func loadView() {
        view = panel
        field.delegate = self

        let column = NSTableColumn(identifier: .init("tab"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 30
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
        merge.identifier = .init("overflowMergePDFs")
        merge.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        merge.imagePosition = .imageLeading
        merge.isHidden = true
        merge.target = self
        merge.action = #selector(mergeSelection)
        merge.emphasized = true
        for child in [field, scroll, empty, merge] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
        }
        listBottom = scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -6)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 6),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -6),
            listBottom,
            merge.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            merge.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -6),
            empty.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 6),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
        ])
    }

    func focusSearch() {
        view.window?.makeFirstResponder(field)
    }

    func refreshChromeColors() {
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            let prompt = L10n.text("Search tabs", "搜索标签页")
            field.refreshTheme(placeholder: prompt)
            empty.stringValue = L10n.text("No matching tabs", "没有匹配的标签页")
            empty.textColor = NightModeStyle.secondaryTextColor
            SettingsChrome.applyButtonContentColor(NightModeStyle.primaryTextColor, to: merge)
            let selected = table.selectedRow
            table.reloadData()
            select(selected)
        }
    }

    @objc private func mergeSelection() { onMerge?() }

    func update(_ fingerprint: TabsFingerprint, mergeCount: Int = 0) {
        let selectionOnly = self.fingerprint?.items == fingerprint.items
        self.fingerprint = fingerprint
        loadViewIfNeeded()
        merge.isHidden = mergeCount < 2
        merge.title = L10n.text("Merge \(mergeCount) Selected PDFs…", "合并所选 \(mergeCount) 份 PDF…")
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            SettingsChrome.applyButtonContentColor(NightModeStyle.primaryTextColor, to: merge)
        }
        listBottom.constant = merge.isHidden ? -6 : -38
        preferredContentSize = NSSize(width: 328, height: (merge.isHidden ? 48 : 80) + CGFloat(min(10, fingerprint.items.count)) * table.rowHeight)
        if let window = view.window {
            let top = window.frame.maxY
            window.setContentSize(preferredContentSize)
            window.setFrameTopLeftPoint(.init(x: window.frame.minX, y: top))
        } else {
            view.setFrameSize(preferredContentSize)
        }
        if selectionOnly { table.reloadData() } else { filter() }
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
        guard !textView.hasMarkedText() else { return false }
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
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        panel.effectiveAppearance.performAsCurrentDrawingAppearance { title.textColor = NightModeStyle.primaryTextColor }
        let numbers = PaneNumberLabel(labelWithString: "")
        numbers.configure(fingerprint?.paneNumbers[item.id] ?? [], focused: fingerprint?.focusedNumber)
        let current = fingerprint?.selectedSessionIDs.contains(item.id) == true
        let mark = NSImageView()
        mark.image = NSImage(systemSymbolName: current ? "checkmark" : "doc", accessibilityDescription:
            current ? L10n.text("Selected", "已选择") : nil)
        mark.symbolConfiguration = .init(pointSize: 11, weight: current ? .semibold : .regular)
        mark.contentTintColor = current ? NightModeStyle.primaryTextColor : NightModeStyle.secondaryTextColor
        mark.widthAnchor.constraint(equalToConstant: 16).isActive = true
        let stack = NSStackView(views: [mark, title, numbers])
        if item.isDirty {
            let dirty = NSImageView()
            dirty.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: L10n.text("Unsaved", "未保存"))
            dirty.symbolConfiguration = .init(pointSize: 5, weight: .regular)
            dirty.contentTintColor = NightModeStyle.annotationBarColor(for: .pink, appearance: panel.effectiveAppearance)
            stack.addArrangedSubview(dirty)
        }
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.toolTip = item.title
        return stack
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ThemedTableRowView.paletteRow()
    }
}
