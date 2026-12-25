import AppKit

enum ThemeChoice: Equatable {
    case light(LightTheme)
    case dark(DarkTheme)

    var title: String {
        switch self {
        case .light(let theme): theme.menuTitle
        case .dark(let theme): theme.menuTitle
        }
    }

    var mode: AppearanceMode {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }

    func applying(to appearance: AppConfiguration.Appearance) -> AppConfiguration.Appearance {
        var updated = appearance
        switch self {
        case .light(let theme): updated.lightTheme = theme
        case .dark(let theme): updated.darkTheme = theme
        }
        return updated
    }

    func matches(_ query: String) -> Bool {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var remainder = folded[...]
        for letter in query where !letter.isWhitespace {
            guard let match = remainder.firstIndex(of: letter) else { return false }
            remainder = remainder[remainder.index(after: match)...]
        }
        return true
    }
}

private final class ThemeSwatches: NSView {
    let colors: [NSColor]

    init(choice: ThemeChoice, appearance: AppConfiguration.Appearance) {
        let descriptor: ThemeDescriptor
        let style: NSAppearance
        switch choice {
        case .light(let theme):
            style = NSAppearance(named: .aqua)!
            descriptor = ThemeRegistry.lightThemes[theme]!.applying(appearance.lightBackground, appearance: .aqua)
        case .dark(let theme):
            style = NSAppearance(named: .darkAqua)!
            descriptor = ThemeRegistry.darkThemes[theme]!.applying(appearance.darkBackground, appearance: .darkAqua)
        }
        colors = [ThemeColorRole.pageBackground, .readerBackdrop, .pageForeground].map {
            descriptor.color(for: $0, appearance: style)
        }
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 48, height: 16) }

    override func draw(_ dirtyRect: NSRect) {
        for (index, color) in colors.enumerated() {
            let circle = NSBezierPath(ovalIn: NSRect(x: 1 + CGFloat(index) * 17, y: bounds.midY - 6.5,
                                                    width: 13, height: 13))
            color.setFill()
            circle.fill()
            NightModeStyle.primaryTextColor.withAlphaComponent(0.22).setStroke()
            circle.lineWidth = 0.75
            circle.stroke()
        }
    }
}

final class ThemePaletteController: NSWindowController, NSWindowDelegate, NSTableViewDelegate,
                                    NSTableViewDataSource, NSSearchFieldDelegate {
    private enum Row {
        case header(AppearanceMode)
        case theme(ThemeChoice)
    }

    private let field = NSSearchField()
    private let cell = ThemedSearchFieldCell(textCell: "")
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: L10n.text("No matching themes", "没有匹配的主题"))
    private let appearance: AppConfiguration.Appearance
    private let current: ThemeChoice
    private var rows: [Row] = []
    private var selectable: [Int] = []
    private weak var parentWindow: NSWindow?
    private let preview: (ThemeChoice) -> Void
    private var completion: ((ThemeChoice?) -> Void)?

    init(appearance: AppConfiguration.Appearance, isDark: Bool, preview: @escaping (ThemeChoice) -> Void,
         completion: @escaping (ThemeChoice?) -> Void) {
        self.appearance = appearance
        current = isDark ? .dark(appearance.darkTheme) : .light(appearance.lightTheme)
        self.preview = preview
        self.completion = completion
        let panel = CompactPalettePanel(size: NSSize(width: 416, height: 356),
            title: ShortcutCommand.switchCurrentTheme.menuTitle, styleMask: [.titled, .fullSizeContentView])
        super.init(window: panel)
        panel.delegate = self
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.onKeyEvent = { [weak self] event in self?.handleKey(event) ?? false }

        field.cell = cell
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.focusRingType = .none
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 14)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.identifier = .init("themeQuery")

        let column = NSTableColumn(identifier: .init("theme"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 30
        table.intercellSpacing = .zero
        table.focusRingType = .none
        table.floatsGroupRows = true
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(chooseClickedRow)
        table.identifier = .init("themes")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        empty.font = .systemFont(ofSize: 13)

        let content = NSView()
        content.wantsLayer = true
        panel.contentView = content
        for view in [field, scroll, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
            field.heightAnchor.constraint(equalToConstant: 32),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 5),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 7),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -7),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -7),
            empty.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(relativeTo parent: NSWindow?) {
        parentWindow = parent
        refreshChromeColors()
        filter()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
    }

    func refreshChromeColors() {
        guard let window else { return }
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            window.backgroundColor = NightModeStyle.readerBackdropColor
            window.contentView?.layer?.backgroundColor = window.backgroundColor.cgColor
            let label = L10n.text("Search themes", "搜索主题")
            cell.applyTheme(to: field, placeholder: label)
            field.setAccessibilityLabel(label)
            empty.textColor = NightModeStyle.secondaryTextColor
            let selected = table.selectedRow
            table.reloadData()
            if selected >= 0 { select(selected) }
        }
    }

    private func filter() {
        let query = field.stringValue.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let light = LightTheme.allCases.map(ThemeChoice.light)
        let dark = DarkTheme.allCases.map(ThemeChoice.dark)
        rows = []
        selectable = []
        for group in current.mode == .dark ? [dark, light] : [light, dark] {
            let matches = group.filter { $0.matches(query) }
            guard let first = matches.first else { continue }
            rows.append(.header(first.mode))
            for choice in matches {
                selectable.append(rows.count)
                rows.append(.theme(choice))
            }
        }
        empty.isHidden = !rows.isEmpty
        table.reloadData()
        let available = (parentWindow?.frame.height ?? 600) - 104
        let height = min(available, 51 + CGFloat(max(1, min(10, rows.count))) * table.rowHeight)
        window?.setContentSize(NSSize(width: 416, height: height))
        (window as? CompactPalettePanel)?.positionNearTop(relativeTo: parentWindow, topOffset: 76)
        window?.layoutIfNeeded()
        if let index = selectable.first(where: { choice(at: $0) == current }) ?? selectable.first {
            select(index)
        }
    }

    private func choice(at index: Int) -> ThemeChoice? {
        guard rows.indices.contains(index), case let .theme(choice) = rows[index] else { return nil }
        return choice
    }

    private func select(_ index: Int) {
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        table.scrollRowToVisible(index - 1)
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 53: dismiss()
        case 36, 76:
            if let choice = choice(at: table.selectedRow) { finish(choice) }
        case 125, 126:
            guard let offset = selectable.firstIndex(of: table.selectedRow) else { return true }
            let step = event.keyCode == 125 ? 1 : -1
            let next = selectable[(offset + step + selectable.count) % selectable.count]
            select(next)
            if let choice = choice(at: next) { preview(choice) }
        default: return false
        }
        return true
    }

    @objc private func chooseClickedRow() {
        if let choice = choice(at: table.clickedRow) { finish(choice) }
    }

    func dismiss(restoreParent: Bool = true) { finish(nil, restoreParent: restoreParent) }

    private func finish(_ choice: ThemeChoice?, restoreParent: Bool = true) {
        guard let completion else { return }
        self.completion = nil
        window?.orderOut(nil)
        if restoreParent { parentWindow?.makeKeyAndOrderFront(nil) }
        completion(choice)
    }

    func windowDidResignKey(_ notification: Notification) { dismiss(restoreParent: false) }
    func windowWillClose(_ notification: Notification) { dismiss() }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { choice(at: row) == nil }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { choice(at: row) != nil }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let item = ThemedTableRowView()
        item.selectionCornerRadius = 6
        item.selectionInsets = NSSize(width: 0, height: 1)
        if choice(at: row) != nil { item.enableHover() }
        return item
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: "")
        let stack = NSStackView()
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 12)
        stack.spacing = 10
        tableView.effectiveAppearance.performAsCurrentDrawingAppearance {
            switch rows[row] {
            case .header(let mode):
                stack.wantsLayer = true
                stack.layer?.backgroundColor = NightModeStyle.readerBackdropColor.cgColor
                label.stringValue = mode.menuTitle
                label.font = .systemFont(ofSize: 11, weight: .semibold)
                label.textColor = NightModeStyle.secondaryTextColor
                stack.addArrangedSubview(label)
            case .theme(let choice):
                stack.addArrangedSubview(ThemeSwatches(choice: choice, appearance: appearance))
                label.stringValue = choice.title
                label.font = .systemFont(ofSize: 13, weight: current == choice ? .medium : .regular)
                label.textColor = NightModeStyle.primaryTextColor
                stack.addArrangedSubview(label)
                if choice == current {
                    stack.addArrangedSubview(NSView())
                    let check = NSImageView(image: NSImage(systemSymbolName: "checkmark",
                        accessibilityDescription: L10n.text("Current theme", "当前主题"))!)
                    check.contentTintColor = NightModeStyle.primaryTextColor
                    stack.addArrangedSubview(check)
                }
            }
        }
        return stack
    }
}
