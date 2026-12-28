import AppKit

@MainActor
protocol FindBarDelegate: AnyObject {
    func findBar(_ view: FindBarView, didSubmitQuery query: String, scope: SearchScope)
    func findBarRequestsSelectNext(_ view: FindBarView)
    func findBarRequestsSelectPrevious(_ view: FindBarView)
    func findBarRequestsActivateSelection(_ view: FindBarView)
    func findBarRequestsNext(_ view: FindBarView)
    func findBarRequestsPrevious(_ view: FindBarView)
    func findBarRequestsClose(_ view: FindBarView)
}

private final class FindQueryField: NSTextField {
    var onCommandFindNext: (() -> Void)?
    var onCommandFindPrevious: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        refreshEditor()
        return true
    }

    func refreshEditor() {
        guard let editor = currentEditor() as? NSTextView, let textColor else { return }
        editor.drawsBackground = false
        editor.textColor = textColor
        editor.insertionPointColor = textColor
        editor.selectedTextAttributes = [
            .foregroundColor: textColor,
            .backgroundColor: textColor.withAlphaComponent(0.16),
        ]
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == [.command], key == "g" {
            onCommandFindNext?()
            return true
        }
        if modifiers == [.command, .shift], key == "g" {
            onCommandFindPrevious?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class FindBarView: NSView, NSTextFieldDelegate {
    weak var delegate: FindBarDelegate?

    private let surface = GlassSurfaceView(frame: .zero)
    private let searchIcon = NSImageView()
    private let queryField = FindQueryField()
    private let scopeControl = NSSegmentedControl(labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let optionsControl = NSSegmentedControl(
        labels: ["Aa", ""],
        trackingMode: .selectAny,
        target: nil,
        action: nil
    )
    private let statusLabel = NSTextField(labelWithString: "")
    private var status = "" {
        didSet {
            statusLabel.toolTip = status.isEmpty ? nil : status
            statusLabel.setAccessibilityLabel(status)
            needsLayout = true
        }
    }
    private let previousButton = ReaderCardButton(frame: .zero)
    private let nextButton = ReaderCardButton(frame: .zero)
    private let closeButton = ReaderCardButton(frame: .zero)
    private let filterButton = ReaderCardButton(frame: .zero)
    private var topInset: CGFloat = 0
    private var usesGlass = false
    private var selectedMatchIndex: Int?
    private var matchCount = 0
    private var keyboardSelectionRequested = false

    var scope: SearchScope {
        scopeControl.selectedSegment == 1 ? .allOpen : .currentDocument
    }

    var searchOptions: SearchOptions {
        SearchOptions(
            isCaseSensitive: optionsControl.isSelected(forSegment: 0),
            matchesWholeWords: optionsControl.isSelected(forSegment: 1)
        )
    }

    init() {
        super.init(frame: .zero)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        searchIcon.setAccessibilityElement(false)
        queryField.identifier = .init("findQuery")
        queryField.focusRingType = .none
        queryField.isBordered = false
        queryField.drawsBackground = false
        queryField.delegate = self
        queryField.font = .systemFont(ofSize: 13)
        queryField.cell?.usesSingleLineMode = true
        queryField.cell?.isScrollable = true
        queryField.onCommandFindNext = { [weak self] in
            guard let self else { return }
            self.delegate?.findBarRequestsNext(self)
        }
        queryField.onCommandFindPrevious = { [weak self] in
            guard let self else { return }
            self.delegate?.findBarRequestsPrevious(self)
        }

        for control in [scopeControl, optionsControl] {
            control.controlSize = .small
            control.target = self
        }
        scopeControl.selectedSegment = 0
        scopeControl.action = #selector(handleScopeChanged)
        optionsControl.identifier = NSUserInterfaceItemIdentifier("findOptionsControl")
        optionsControl.action = #selector(handleOptionsChanged)

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.alignment = .right
        statusLabel.lineBreakMode = .byTruncatingMiddle
        for (button, symbol, action) in [
            (previousButton, "chevron.up", #selector(handlePrevious)),
            (nextButton, "chevron.down", #selector(handleNext)),
            (closeButton, "xmark", #selector(handleClose)),
            (filterButton, "line.3.horizontal.decrease.circle", #selector(showFilters)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
        }
        filterButton.identifier = .init("findFilters")
        closeButton.identifier = .init("findClose")
        for child in [surface, searchIcon, queryField, statusLabel, scopeControl, optionsControl,
                      filterButton, previousButton, nextButton, closeButton] {
            addSubview(child)
        }
        refreshLanguage()
        refreshChromeColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 44 + topInset)
    }

    func setTopInset(_ inset: CGFloat) {
        guard inset != topInset else { return }
        topInset = inset
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        let width = min(max(0, bounds.width - 12), 760)
        guard width > 0 else { return }
        let bar = NSRect(x: floor((bounds.width - width) / 2), y: 5, width: width, height: 34)
        surface.frame = bar
        searchIcon.frame = NSRect(x: bar.minX + 10, y: bar.midY - 8, width: 16, height: 16)
        var right = bar.maxX - 4
        func place(_ view: NSView, width: CGFloat, height: CGFloat = 26, gap: CGFloat = 0) {
            right -= width
            view.frame = NSRect(x: right, y: bar.midY - height / 2, width: width, height: height)
            right -= gap
        }
        place(closeButton, width: 25, gap: 2)
        place(nextButton, width: 25)
        place(previousButton, width: 25, gap: 4)
        let filters = [scopeControl, optionsControl]
        let compact = width < filters.reduce(CGFloat(374)) { $0 + ceil($1.intrinsicContentSize.width) }
        for control in filters { control.isHidden = compact }
        filterButton.isHidden = !compact
        if compact {
            place(filterButton, width: 25, gap: 4)
        } else {
            for control in filters {
                let size = control.intrinsicContentSize
                place(control, width: ceil(size.width), height: size.height, gap: 6)
            }
        }
        let left = searchIcon.frame.maxX + 5
        let shortCount = !status.isEmpty && selectedMatchIndex == nil && compact && (matchCount > 0 || width < 365)
        let display = shortCount ? String(matchCount) : status
        if statusLabel.stringValue != display { statusLabel.stringValue = display }
        let statusWidth = display.isEmpty ? 0 : min(ceil(statusLabel.intrinsicContentSize.width) + 4, max(0, right - left - 125))
        place(statusLabel, width: statusWidth, height: 16, gap: 5)
        queryField.frame = NSRect(x: left, y: bar.midY - 9, width: max(0, right - left), height: 18)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    func refreshChromeColors(usesGlass: Bool) {
        self.usesGlass = usesGlass
        refreshChromeColors()
    }

    private func refreshChromeColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            surface.applyGlass(usesGlass, radius: 11)
            let dark = ThemeHexColor(color: NightModeStyle.readerBackdropColor)!.components.luminance <= 0.179
            let native = NSAppearance(named: dark ? .darkAqua : .aqua)
            for control in [scopeControl, optionsControl, queryField] as [NSControl] {
                if control.appearance?.name != native?.name { control.appearance = native }
            }
            searchIcon.contentTintColor = NightModeStyle.secondaryTextColor
            queryField.textColor = NightModeStyle.primaryTextColor.usingColorSpace(.sRGB)
            queryField.refreshEditor()
            refreshPlaceholder()
            statusLabel.textColor = NightModeStyle.secondaryTextColor
            for button in [previousButton, nextButton, closeButton, filterButton] {
                button.contentTintColor = NightModeStyle.secondaryTextColor
            }
        }
    }

    func focusQueryField() {
        window?.makeFirstResponder(queryField)
        queryField.currentEditor()?.selectAll(nil)
    }

    func setQuery(_ text: String) {
        queryField.stringValue = text
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
    }

    func setScope(_ scope: SearchScope) {
        scopeControl.selectedSegment = scope == .allOpen ? 1 : 0
        refreshPlaceholder()
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
    }

    func setSearchOptions(_ options: SearchOptions) {
        optionsControl.setSelected(options.isCaseSensitive, forSegment: 0)
        optionsControl.setSelected(options.matchesWholeWords, forSegment: 1)
        updateFilterButton()
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
    }

    func refreshLanguage() {
        scopeControl.setLabel(L10n.text("This Document", "当前文档"), forSegment: 0)
        scopeControl.setLabel(L10n.text("All Open", "所有已打开文档"), forSegment: 1)
        optionsControl.setLabel(L10n.text("Word", "全词"), forSegment: 1)
        optionsControl.setToolTip(L10n.text("Match Case", "区分大小写"), forSegment: 0)
        optionsControl.setToolTip(L10n.text("Match Whole Word", "匹配完整单词"), forSegment: 1)
        for (button, label) in [
            (previousButton, L10n.text("Previous match", "上一处匹配")),
            (nextButton, L10n.text("Next match", "下一处匹配")),
            (closeButton, L10n.text("Close Find (Esc)", "关闭查找（Esc）")),
            (filterButton, L10n.text("Search scope and options", "搜索范围和选项")),
        ] {
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        refreshPlaceholder()
        needsLayout = true
        if !status.isEmpty { setStatus(matchIndex: selectedMatchIndex, totalMatches: matchCount) }
    }

    func setStatus(matchIndex: Int?, totalMatches: Int) {
        matchCount = totalMatches
        selectedMatchIndex = totalMatches > 0 ? matchIndex : nil
        if queryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status = ""
        } else if totalMatches == 0 {
            status = L10n.text("No matches", "没有匹配结果")
        } else if let index = matchIndex {
            status = "\(index + 1) / \(totalMatches)"
        } else {
            status = L10n.text("\(totalMatches) matches", "\(totalMatches) 个匹配结果")
        }
    }

    var testingStatusText: String { status }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        status = ""
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            keyboardSelectionRequested = true
            delegate?.findBarRequestsSelectPrevious(self)
            if selectedMatchIndex == nil {
                keyboardSelectionRequested = false
            }
            return true
        case #selector(NSResponder.moveDown(_:)):
            keyboardSelectionRequested = true
            delegate?.findBarRequestsSelectNext(self)
            if selectedMatchIndex == nil {
                keyboardSelectionRequested = false
            }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if keyboardSelectionRequested, selectedMatchIndex != nil {
                delegate?.findBarRequestsActivateSelection(self)
                keyboardSelectionRequested = false
            } else {
                delegate?.findBar(self, didSubmitQuery: queryField.stringValue, scope: scope)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            delegate?.findBarRequestsClose(self)
            return true
        default:
            return false
        }
    }

    // MARK: - Actions

    private func refreshPlaceholder() {
        queryField.placeholderAttributedString = NSAttributedString(
            string: scope.placeholder, attributes: [
                .foregroundColor: ThemeManager.shared.snapshot.descriptor(for: effectiveAppearance)
                    .color(for: .tertiaryText, appearance: effectiveAppearance),
            ]
        )
        queryField.setAccessibilityLabel(scope.placeholder)
        updateFilterButton()
    }

    private func updateFilterButton() {
        filterButton.emphasized = scope == .allOpen || searchOptions != .default
    }

    @objc private func showFilters() {
        filterMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: filterButton)
    }

    func filterMenu() -> NSMenu {
        let menu = NSMenu()
        for (group, control) in [scopeControl, optionsControl].enumerated() {
            if group == 1 { menu.addItem(.separator()) }
            for index in 0..<control.segmentCount {
                let title = group == 0 ? control.label(forSegment: index) : control.toolTip(forSegment: index)
                let item = menu.addItem(withTitle: title!, action: #selector(selectFilter), keyEquivalent: "")
                item.target = self
                item.representedObject = control
                item.tag = index
                item.state = control.isSelected(forSegment: index) ? .on : .off
            }
        }
        return menu
    }

    @objc private func selectFilter(_ sender: NSMenuItem) {
        if sender.representedObject as? NSSegmentedControl === scopeControl {
            scopeControl.selectedSegment = sender.tag
            handleScopeChanged()
        } else {
            optionsControl.setSelected(!optionsControl.isSelected(forSegment: sender.tag), forSegment: sender.tag)
            handleOptionsChanged()
        }
    }

    @objc
    private func handlePrevious() {
        delegate?.findBarRequestsPrevious(self)
    }

    @objc
    private func handleNext() {
        delegate?.findBarRequestsNext(self)
    }

    @objc
    private func handleClose() {
        delegate?.findBarRequestsClose(self)
    }

    @objc
    private func handleScopeChanged() {
        let scope = scope
        refreshPlaceholder()
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
        let trimmed = queryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            status = ""
            return
        }
        delegate?.findBar(self, didSubmitQuery: queryField.stringValue, scope: scope)
    }

    @objc
    private func handleOptionsChanged() {
        updateFilterButton()
        selectedMatchIndex = nil
        keyboardSelectionRequested = false
        let trimmed = queryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            status = ""
        }
        delegate?.findBar(self, didSubmitQuery: queryField.stringValue, scope: scope)
    }
}
