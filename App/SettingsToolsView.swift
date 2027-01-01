import AppKit

final class SettingsToolsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onLayout: ((CommandLayout) -> Void)?
    var onShortcut: ((ShortcutCommand, KeyboardShortcut?) -> Void)?
    var onToolbar: ((PDFToolbarOptions) -> Void)?
    private let visibility = SettingsPopUpButton()
    private let position = SettingsPopUpButton()
    private let reset = SettingsListActionButton(label: L10n.text("Restore Defaults", "恢复默认"))
    private let options = NSStackView()
    private let heading = NSTextField(labelWithString: "")
    private let error = NSTextField(wrappingLabelWithString: "")
    private let table = NSTableView()
    private let rowType = NSPasteboard.PasteboardType("local.yfff.Serein.toolRow")
    private var choices: [CommandSurface: SettingsCategoryButton] = [:]
    private var surface = CommandSurface.editingToolbar
    private var items: [CommandLayout.Item] = []
    private var configuration = AppConfiguration.default

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("toolsPage")
        let navigation = SettingsForm.page([makeChoices(toolbar: true), makeChoices(toolbar: false)])
        let divider = NSView()
        divider.identifier = .init("settingsDivider")
        let header = makeHeader()
        let scroll = makeTable()
        SettingsChrome.setTextStyle(.error, for: error)
        error.font = .systemFont(ofSize: 12)
        error.isHidden = true
        let content = NSStackView(views: [header, error, scroll])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 7
        for view in [navigation, divider, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.topAnchor.constraint(equalTo: topAnchor).isActive = true
            view.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            navigation.leadingAnchor.constraint(equalTo: leadingAnchor),
            navigation.widthAnchor.constraint(equalToConstant: 148),
            divider.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 8),
            divider.widthAnchor.constraint(equalToConstant: 0.5),
            content.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 15),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.widthAnchor.constraint(equalTo: content.widthAnchor),
            error.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        select(surface)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeChoices(toolbar: Bool) -> NSView {
        let label = NSTextField(labelWithString: toolbar ? L10n.text("Toolbars", "工具栏") : L10n.text("Context Menus", "右键菜单"))
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        SettingsChrome.setTextStyle(.secondary, for: label)
        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.setCustomSpacing(5, after: label)
        for list in CommandSurface.allCases where list.isToolbar == toolbar {
            let button = SettingsCategoryButton(title: "  " + list.title, target: self, action: #selector(changeSurface(_:)))
            button.identifier = .init("toolList." + list.rawValue)
            button.setAccessibilityLabel(list.title)
            button.alignment = .left
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.font = .systemFont(ofSize: 13)
            button.focusRingType = .none
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            button.heightAnchor.constraint(equalToConstant: 25).isActive = true
            choices[list] = button
        }
        return stack
    }

    private func makeHeader() -> NSView {
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        reset.target = self
        reset.action = #selector(restore)
        reset.identifier = .init("restoreToolList")
        let title = NSStackView(views: [heading, NSView(), reset])
        for option in PDFToolbarOptions.Visibility.allCases { visibility.addItem(withTitle: option.title) }
        for edge in PDFToolbarOptions.Edge.allCases { position.addItem(withTitle: edge.title) }
        visibility.setAccessibilityLabel(L10n.text("Toolbar visibility", "工具栏显示方式"))
        position.setAccessibilityLabel(L10n.text("Toolbar position", "工具栏停靠位置"))
        for popup in [visibility, position] {
            popup.target = self
            popup.action = #selector(changeOptions)
        }
        let label = NSTextField(labelWithString: L10n.text("All Toolbars", "所有工具栏"))
        for view in [label, NSView(), visibility, position] { options.addArrangedSubview(view) }
        options.spacing = 6
        options.identifier = .init("toolOptions")
        let drag = NSTextField(labelWithString: L10n.text("Drag to reorder", "拖动排序"))
        let keys = NSTextField(labelWithString: L10n.text("Shortcut", "快捷键"))
        let show = NSTextField(labelWithString: L10n.text("Show", "显示"))
        for field in [drag, keys, show] {
            field.font = .systemFont(ofSize: 12)
            field.alignment = .center
            SettingsChrome.setTextStyle(.secondary, for: field)
        }
        let columns = NSStackView(views: [drag, NSView(), keys, show])
        columns.edgeInsets = NSEdgeInsets(top: 6, left: 5, bottom: 0, right: 7)
        columns.spacing = 8
        keys.widthAnchor.constraint(equalToConstant: SettingsShortcutCaptureButton.columnWidth).isActive = true
        show.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let header = NSStackView(views: [title, options, columns])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 0
        columns.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        title.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        options.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        return header
    }

    private func makeTable() -> NSScrollView {
        let column = NSTableColumn(identifier: .init("action"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.identifier = .init("toolList")
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 33
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.registerForDraggedTypes([rowType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.draggingDestinationFeedbackStyle = .gap
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        scroll.borderType = .noBorder
        return scroll
    }

    func update(_ newValue: AppConfiguration) {
        let refresh = newValue.shortcuts != configuration.shortcuts || newValue.commandLayout != configuration.commandLayout
            || (surface == .colorMenu && newValue.annotations.highlights != configuration.annotations.highlights)
        configuration = newValue
        let options = configuration.layout.pdfToolbar
        visibility.selectItem(withTitle: options.visibility.title)
        position.selectItem(withTitle: options.edge.title)
        if refresh { reload() }
    }

    func showError(_ message: String) {
        error.stringValue = message
        error.isHidden = message.isEmpty
    }

    @objc private func changeSurface(_ button: NSButton) {
        guard let choice = choices.first(where: { $0.value === button })?.key else { return }
        select(choice)
    }

    func select(_ list: CommandSurface) {
        surface = list
        showError("")
        for (choice, button) in choices {
            button.state = choice == list ? .on : .off
            SettingsChrome.apply(to: button)
        }
        heading.stringValue = list.title
        table.setAccessibilityLabel(list.title)
        options.isHidden = !list.isToolbar
        reload()
        table.scrollRowToVisible(0)
    }

    private func reload() {
        items = configuration.commandLayout.items(for: surface)
        reset.isEnabled = configuration.commandLayout.isCustomized(surface)
        reset.alphaValue = reset.isEnabled ? 1 : 0.42
        table.reloadData()
    }

    @objc private func restore() {
        var layout = configuration.commandLayout
        layout.reset(surface)
        onLayout?(layout)
    }

    @objc private func changeOptions() {
        onToolbar?(.init(visibility: PDFToolbarOptions.Visibility.allCases[visibility.indexOfSelectedItem],
                         edge: PDFToolbarOptions.Edge.allCases[position.indexOfSelectedItem]))
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let command = item.command
        let title: String
        if let index = ShortcutCommand.highlightColors.firstIndex(of: command) {
            title = "\(index + 1)  " + configuration.annotations.highlights.colors[index].menuTitle
        } else if command == .toggleAllPagesOverview {
            title = L10n.text("Exit Overview", "退出概览")
        } else {
            title = command.annotationMarkupType?.modeTitle ?? command.toolbarLabel ?? command.menuTitle
        }
        let cell = ToolRow(title: title, item: item, icon: surface.icon(for: command), binding: configuration.shortcuts.bindings[command])
        cell.capture.onShortcutCaptured = { [weak self] in self?.onShortcut?(command, $0) }
        cell.toggle.target = self
        cell.toggle.action = #selector(toggleItem(_:))
        cell.toggle.tag = row
        cell.move = { [weak self] offset in self?.move(from: row, to: row + offset) }
        return cell
    }

    @objc private func toggleItem(_ sender: SettingsSwitch) {
        var changed = items
        changed[sender.tag].isVisible = sender.state == .on
        save(changed)
    }

    private func save(_ changed: [CommandLayout.Item]) {
        var layout = configuration.commandLayout
        layout.setItems(changed, for: surface)
        onLayout?(layout)
    }

    func move(from row: Int, to destination: Int) {
        guard items.indices.contains(row), items.indices.contains(destination), row != destination else { return }
        var changed = items
        let item = changed.remove(at: row)
        changed.insert(item, at: destination)
        save(changed)
        table.scrollRowToVisible(destination)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let data = NSPasteboardItem()
        data.setString(String(row), forType: rowType)
        return data
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === table else { return [] }
        table.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let raw = info.draggingPasteboard.string(forType: rowType), let source = Int(raw),
              items.indices.contains(source) else { return false }
        move(from: source, to: row > source ? row - 1 : row)
        return true
    }
}

private final class ToolRow: NSTableCellView {
    let toggle = SettingsSwitch(frame: .zero)
    let capture = SettingsShortcutCaptureButton(frame: .zero)
    var move: ((Int) -> Void)?

    init(title: String, item: CommandLayout.Item, icon: NSImage?, binding: KeyboardShortcut?) {
        super.init(frame: .zero)
        identifier = .init("toolRow." + item.command.rawValue)
        let handle = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)!)
        handle.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        handle.toolTip = L10n.text("Drag to reorder", "拖动排序")
        toggle.state = item.isVisible ? .on : .off
        toggle.setAccessibilityLabel(L10n.text("Show \(title)", "显示\(title)"))
        toggle.identifier = .init("toolVisible." + item.command.rawValue)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = title
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !item.isVisible { SettingsChrome.setTextStyle(.secondary, for: label) }
        capture.builtIn = item.command.settingsShortcutSequence
        capture.shortcut = binding
        capture.setAccessibilityLabel(L10n.text("Shortcut for \(title)", "\(title)的快捷键"))
        capture.identifier = .init("toolShortcut." + item.command.rawValue)
        let stack = NSStackView(views: [handle, label, NSView(), capture, toggle])
        if icon != nil || item.command.shortcutSection == .pdfToolbar {
            let symbol = NSImageView()
            symbol.image = icon
            symbol.symbolConfiguration = .init(pointSize: 13, weight: .medium)
            symbol.setAccessibilityHidden(true)
            symbol.widthAnchor.constraint(equalToConstant: 18).isActive = true
            stack.insertArrangedSubview(symbol, at: 1)
        }
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            handle.widthAnchor.constraint(equalToConstant: 16),
            capture.widthAnchor.constraint(equalToConstant: SettingsShortcutCaptureButton.columnWidth),
        ])
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: L10n.text("Move Up", "上移"), target: self, selector: #selector(moveItemUp)),
            NSAccessibilityCustomAction(name: L10n.text("Move Down", "下移"), target: self, selector: #selector(moveItemDown)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { SettingsChrome.apply(to: self) }
    }

    @objc private func moveItemUp() -> Bool { move?(-1); return true }
    @objc private func moveItemDown() -> Bool { move?(1); return true }
}
