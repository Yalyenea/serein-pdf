import AppKit

private final class OpenTabsSwitcherPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent) -> Void)?

    init(size: NSSize, title: String) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.title = title
        isFloatingPanel = true
        level = .modalPanel
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.fullScreenAuxiliary]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onFlagsChanged?(event) }
        if event.type == .keyDown, onKeyEvent?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKeyEvent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    func center(relativeTo parentWindow: NSWindow?) {
        let target = parentWindow?.frame ?? NSScreen.main?.visibleFrame ?? frame
        let visible = parentWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? target
        let origin = NSPoint(
            x: min(max(target.midX - frame.width / 2, visible.minX + 12), visible.maxX - frame.width - 12),
            y: min(max(target.midY - frame.height / 2, visible.minY + 12), visible.maxY - frame.height - 12)
        )
        setFrameOrigin(origin)
    }
}

private final class OpenTabsSurfaceView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

private final class OpenTabsSwitcherTableView: NSTableView {
    var onHoverRowChange: ((Int?) -> Void)?
    private var trackingArea: NSTrackingArea?
    private var hoveredRow: Int?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        setHoveredRow(nil)
    }

    func clearHover() {
        setHoveredRow(nil)
    }

    private func updateHover(at point: NSPoint) {
        let row = self.row(at: point)
        setHoveredRow(row >= 0 ? row : nil)
    }

    private func setHoveredRow(_ row: Int?) {
        guard hoveredRow != row else { return }
        hoveredRow = row
        onHoverRowChange?(row)
    }
}

private final class OpenTabsSwitcherTableRowView: NSTableRowView {
    static let cornerRadius: CGFloat = TabChrome.glassRadius
    var usesGlass = false { didSet { if oldValue != usesGlass { needsDisplay = true } } }
    var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let fillColor = usesGlass
            ? NightModeStyle.primaryTextColor.withAlphaComponent(0.11)
            : NightModeStyle.selectedChromeBackgroundColor
        fillColor.setFill()
        NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0, dy: 1),
            xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius
        ).fill()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard !isSelected, isHovered else { return }
        let hoverColor = NightModeStyle.primaryTextColor.withAlphaComponent(usesGlass ? 0.06 : 0.045)
        hoverColor.setFill()
        NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0, dy: 1),
            xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius
        ).fill()
    }
}

private final class OpenTabsSwitcherRowView: NSTableCellView {
    private let activeIndicator = NSView()
    private let leadingStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let dirtyIndicator = NSView()
    private let folderLabel = NSTextField(labelWithString: "")
    private let trailingStack = NSStackView()
    private let paneLabel = PaneNumberLabel(labelWithString: "")
    private let pageLabel = NSTextField(labelWithString: "")

    private var item: OpenTabsPaletteItem?
    private var showsFolder = false
    private var isHighlighted = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        activeIndicator.wantsLayer = true
        activeIndicator.layer?.cornerRadius = 2
        activeIndicator.translatesAutoresizingMaskIntoConstraints = false
        activeIndicator.setAccessibilityElement(false)

        dirtyIndicator.wantsLayer = true
        dirtyIndicator.layer?.cornerRadius = 2.5
        dirtyIndicator.translatesAutoresizingMaskIntoConstraints = false
        dirtyIndicator.setAccessibilityElement(false)

        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        folderLabel.font = .systemFont(ofSize: 11)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.maximumNumberOfLines = 1
        folderLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        leadingStack.orientation = .horizontal
        leadingStack.alignment = .centerY
        leadingStack.spacing = 6
        leadingStack.detachesHiddenViews = true
        leadingStack.translatesAutoresizingMaskIntoConstraints = false
        leadingStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leadingStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [titleLabel, dirtyIndicator, folderLabel] as [NSView] {
            leadingStack.addArrangedSubview(view)
        }

        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.lineBreakMode = .byClipping
        pageLabel.maximumNumberOfLines = 1
        pageLabel.setContentHuggingPriority(.required, for: .horizontal)
        pageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        paneLabel.setContentHuggingPriority(.required, for: .horizontal)
        paneLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 6
        trailingStack.detachesHiddenViews = true
        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingStack.addArrangedSubview(paneLabel)
        trailingStack.addArrangedSubview(pageLabel)

        addSubview(activeIndicator)
        addSubview(leadingStack)
        addSubview(trailingStack)

        NSLayoutConstraint.activate([
            activeIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            activeIndicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            activeIndicator.widthAnchor.constraint(equalToConstant: 4),
            activeIndicator.heightAnchor.constraint(equalToConstant: 4),

            dirtyIndicator.widthAnchor.constraint(equalToConstant: 5),
            dirtyIndicator.heightAnchor.constraint(equalToConstant: 5),

            leadingStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            leadingStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -12),
            leadingStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(item: OpenTabsPaletteItem, showsFolder: Bool, isHighlighted: Bool) {
        self.item = item
        self.showsFolder = showsFolder
        self.isHighlighted = isHighlighted

        titleLabel.stringValue = item.title
        dirtyIndicator.isHidden = !item.isDirty
        activeIndicator.isHidden = !item.isActive

        let folder = showsFolder ? item.folderName : ""
        folderLabel.stringValue = folder
        folderLabel.isHidden = folder.isEmpty

        paneLabel.configure(item.paneNumbers, focused: item.focusedPaneNumber)
        pageLabel.stringValue = item.compactPageText
        toolTip = item.subtitle

        let accessibilityParts = [item.title, item.pageText].filter { !$0.isEmpty }
        setAccessibilityLabel(accessibilityParts.joined(separator: ", "))
        refreshColors()
    }

    func setHighlighted(_ highlighted: Bool) {
        guard isHighlighted != highlighted else { return }
        isHighlighted = highlighted
        refreshColors()
    }

    func refreshColors() {
        guard let item else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let emphasized = isHighlighted || item.isActive
            titleLabel.font = .systemFont(ofSize: 13, weight: emphasized ? .medium : .regular)
            titleLabel.textColor = emphasized
                ? NightModeStyle.primaryTextColor
                : NightModeStyle.secondaryTextColor
            folderLabel.textColor = NightModeStyle.tertiaryTextColor
            pageLabel.textColor = isHighlighted
                ? NightModeStyle.secondaryTextColor
                : NightModeStyle.tertiaryTextColor
            activeIndicator.layer?.backgroundColor = (isHighlighted
                ? NightModeStyle.primaryTextColor.withAlphaComponent(0.75)
                : NightModeStyle.secondaryTextColor.withAlphaComponent(0.65)).cgColor
            dirtyIndicator.layer?.backgroundColor = NightModeStyle.highlightColor(
                for: .pink,
                appearance: effectiveAppearance
            ).cgColor
            paneLabel.refreshColors()
        }
    }
}

@MainActor
final class OpenTabsPaletteController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static let basePanelWidth: CGFloat = 460
    private static let cornerRadius: CGFloat = 14
    private static let listInset: CGFloat = 6
    private static let rowHeight: CGFloat = 36
    private static let maximumVisibleRows = 10
    private static let footerHeight: CGFloat = 28

    private let onActivateSession: (UUID, ReaderSplitLayout?) -> Void
    private let modifierFlags: () -> NSEvent.ModifierFlags
    private var state = OpenTabsPaletteState()
    private var duplicateTitles: Set<String> = []
    private var activationMode: OpenTabsPaletteActivationMode = .explicitSelection
    private var isApplyingSelection = false
    private var hoveredRow: Int?

    private let surfaceView = OpenTabsSurfaceView()
    private var glassBackground: NSView?
    private let tableView = OpenTabsSwitcherTableView()
    private let scrollView = NSScrollView()
    private let footerDivider = NSView()
    private let footerLabel = NSTextField(labelWithString: "")
    private var scrollBottomToFooter: NSLayoutConstraint?
    private var scrollBottomToSurface: NSLayoutConstraint?

    private var rightSplitShortcut: KeyboardShortcut? = KeyboardShortcut(key: "return", modifiers: [.option])
    private var downSplitShortcut: KeyboardShortcut? = KeyboardShortcut(key: "return", modifiers: [.option, .shift])

    private var isGlassActive: Bool {
        if #available(macOS 26.0, *) { return usesGlass }
        return false
    }

    var usesGlass = false {
        didSet {
            guard oldValue != usesGlass else { return }
            refreshChromeColors()
        }
    }

    init(
        modifierFlags: @escaping () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
        onActivateSession: @escaping (UUID, ReaderSplitLayout?) -> Void
    ) {
        self.modifierFlags = modifierFlags
        self.onActivateSession = onActivateSession
        let panel = OpenTabsSwitcherPanel(
            size: NSSize(width: Self.basePanelWidth, height: 140),
            title: L10n.text("Open Tabs", "已打开标签页")
        )
        super.init(window: panel)
        panel.delegate = self
        panel.onKeyEvent = { [weak self] in self?.handlePaletteKeyEvent($0) ?? false }
        panel.onFlagsChanged = { [weak self] in self?.handleFlagsChanged($0) }
        buildInterface(in: panel)
        refreshChromeColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configureSplitShortcuts(right: KeyboardShortcut?, down: KeyboardShortcut?) {
        rightSplitShortcut = right
        downSplitShortcut = down
        updateFooter()
    }

    private var showsFooter: Bool {
        activationMode == .explicitSelection
    }

    func show(items: [OpenTabsPaletteItem], activationMode: OpenTabsPaletteActivationMode, relativeTo parentWindow: NSWindow?) {
        self.activationMode = activationMode
        state.replaceItems(items, activationMode: activationMode)
        duplicateTitles = Self.duplicateTitles(in: items)
        hoveredRow = nil
        tableView.clearHover()
        window?.appearance = parentWindow?.appearance
        updateFooterVisibility()
        updateFooter()
        refreshChromeColors()
        guard let window else { return }

        let targetFrame = parentWindow?.frame ?? NSScreen.main?.visibleFrame ?? window.frame
        let availableWidth = max(320, (parentWindow?.screen?.visibleFrame.width ?? targetFrame.width) - 48)
        let footerWidth = showsFooter ? ceil(footerLabel.fittingSize.width) + 28 : 0
        let width = min(max(Self.basePanelWidth, footerWidth), availableWidth)
        let visibleRows = max(1, min(items.count, Self.maximumVisibleRows))
        let footerSpace = showsFooter ? Self.footerHeight + Self.listInset + 0.5 : 0
        let contentHeight = CGFloat(visibleRows) * Self.rowHeight + Self.listInset * 2 + footerSpace
        let maxHeight = max(80, (parentWindow?.screen?.visibleFrame.height ?? targetFrame.height) - 48)
        window.setContentSize(NSSize(width: width, height: min(contentHeight, maxHeight)))
        (window as? OpenTabsSwitcherPanel)?.center(relativeTo: parentWindow)
        window.invalidateShadow()

        let wasVisible = window.isVisible
        let willCommitImmediately: Bool
        if case .heldControl = activationMode, !modifierFlags().contains(.control) {
            willCommitImmediately = true
        } else {
            willCommitImmediately = false
        }

        if !wasVisible && !willCommitImmediately && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 0
        } else {
            window.alphaValue = 1
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(tableView)
        NSApp.activate()
        if !wasVisible && !willCommitImmediately && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }
        activateIfControlReleased(modifierFlags())
    }

    func advance(reverse: Bool) {
        guard window?.isVisible == true else { return }
        state.moveHighlight(delta: reverse ? -1 : 1)
        applySelection()
    }

    override func close() {
        activationMode = .explicitSelection
        hoveredRow = nil
        tableView.clearHover()
        super.close()
    }

    func windowDidResignKey(_ notification: Notification) {
        if case .heldControl = activationMode { close() }
    }

    func refreshChromeColors() {
        guard let window else { return }
        refreshSurface()
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            footerDivider.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.08).cgColor
            updateFooter()
            reloadUI()
        }
        window.invalidateShadow()
    }

    private func refreshSurface() {
        let glassEnabled = isGlassActive
        if #available(macOS 26.0, *), glassEnabled {
            if glassBackground == nil {
                let glass = NSGlassEffectView()
                glass.identifier = .init("openTabsGlass")
                glass.translatesAutoresizingMaskIntoConstraints = false
                glass.style = .regular
                glass.cornerRadius = Self.cornerRadius
                glass.setAccessibilityElement(false)
                surfaceView.addSubview(glass, positioned: .below, relativeTo: nil)
                NSLayoutConstraint.activate([
                    glass.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor),
                    glass.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor),
                    glass.topAnchor.constraint(equalTo: surfaceView.topAnchor),
                    glass.bottomAnchor.constraint(equalTo: surfaceView.bottomAnchor),
                ])
                glassBackground = glass
            }
            (glassBackground as? NSGlassEffectView)?.refreshSelectionTint()
        } else {
            glassBackground?.removeFromSuperview()
            glassBackground = nil
        }

        surfaceView.effectiveAppearance.performAsCurrentDrawingAppearance {
            surfaceView.layer?.cornerCurve = .continuous
            surfaceView.layer?.cornerRadius = Self.cornerRadius
            surfaceView.layer?.masksToBounds = !glassEnabled
            surfaceView.layer?.backgroundColor = glassEnabled
                ? nil
                : NightModeStyle.readerBackdropColor.withAlphaComponent(0.96).cgColor
            surfaceView.layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.14).cgColor
            surfaceView.layer?.borderWidth = glassEnabled ? 0 : 0.5
        }
    }

    private func buildInterface(in panel: NSPanel) {
        surfaceView.wantsLayer = true
        surfaceView.identifier = .init("openTabsSurface")
        surfaceView.onAppearanceChange = { [weak self] in
            guard self?.window?.isVisible == true else { return }
            self?.refreshChromeColors()
        }
        panel.contentView = surfaceView

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tab"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = Self.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.focusRingType = .none
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(openClickedItem)
        tableView.onHoverRowChange = { [weak self] row in
            self?.updateHoveredRow(row)
        }

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = tableView

        footerDivider.wantsLayer = true
        footerDivider.setAccessibilityElement(false)

        footerLabel.identifier = .init("openTabsFooter")
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.maximumNumberOfLines = 1

        for view in [scrollView, footerDivider, footerLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            surfaceView.addSubview(view)
        }

        scrollBottomToFooter = scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -Self.listInset)
        scrollBottomToSurface = scrollView.bottomAnchor.constraint(equalTo: surfaceView.bottomAnchor, constant: -Self.listInset)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: Self.listInset),
            scrollView.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -Self.listInset),
            scrollView.topAnchor.constraint(equalTo: surfaceView.topAnchor, constant: Self.listInset),

            footerDivider.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: 12),
            footerDivider.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -12),
            footerDivider.heightAnchor.constraint(equalToConstant: 0.5),
            footerDivider.bottomAnchor.constraint(equalTo: surfaceView.bottomAnchor, constant: -Self.footerHeight),

            footerLabel.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: 14),
            footerLabel.trailingAnchor.constraint(lessThanOrEqualTo: surfaceView.trailingAnchor, constant: -14),
            footerLabel.centerYAnchor.constraint(equalTo: surfaceView.bottomAnchor, constant: -(Self.footerHeight / 2)),
        ])
        updateFooterVisibility()
    }

    private func updateFooterVisibility() {
        let visible = showsFooter
        footerDivider.isHidden = !visible
        footerLabel.isHidden = !visible
        if visible {
            scrollBottomToSurface?.isActive = false
            scrollBottomToFooter?.isActive = true
        } else {
            scrollBottomToFooter?.isActive = false
            scrollBottomToSurface?.isActive = true
        }
    }

    private func reloadUI() {
        isApplyingSelection = true
        tableView.reloadData()
        scrollView.isHidden = state.items.isEmpty
        applySelection()
        isApplyingSelection = false
    }

    private func applySelection() {
        isApplyingSelection = true
        if let index = state.highlightedIndex {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            tableView.scrollRowToVisible(index)
        } else {
            tableView.deselectAll(nil)
        }
        syncVisibleRowStates()
        isApplyingSelection = false
    }

    private func syncVisibleRowStates() {
        let highlighted = state.highlightedIndex
        for row in 0..<tableView.numberOfRows {
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? OpenTabsSwitcherRowView {
                cell.setHighlighted(row == highlighted)
            }
            if let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) as? OpenTabsSwitcherTableRowView {
                rowView.usesGlass = isGlassActive
                rowView.isHovered = row == hoveredRow
            }
        }
    }

    private func updateHoveredRow(_ row: Int?) {
        let previous = hoveredRow
        hoveredRow = row
        if let previous, previous < tableView.numberOfRows,
           let rowView = tableView.rowView(atRow: previous, makeIfNecessary: false) as? OpenTabsSwitcherTableRowView {
            rowView.isHovered = false
        }
        if let row, row < tableView.numberOfRows,
           let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) as? OpenTabsSwitcherTableRowView {
            rowView.isHovered = true
        }
    }

    private func activateHighlightedAndClose(splitLayout: ReaderSplitLayout? = nil) {
        guard let sessionID = state.highlightedItem?.sessionID else { return }
        close()
        onActivateSession(sessionID, splitLayout)
    }

    private func updateFooter() {
        guard showsFooter else {
            footerLabel.stringValue = ""
            return
        }
        let appearance = window?.effectiveAppearance ?? surfaceView.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            var hints: [(key: String, action: String)] = [("↩", L10n.text("Open", "打开"))]
            if let rightSplitShortcut {
                hints.append((rightSplitShortcut.displayString, L10n.text("Split right", "向右分屏")))
            }
            if let downSplitShortcut {
                hints.append((downSplitShortcut.displayString, L10n.text("Split below", "向下分屏")))
            }
            hints.append(("Esc", L10n.text("Cancel", "取消")))

            let result = NSMutableAttributedString()
            let keyFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            let labelFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            let keyColor = NightModeStyle.secondaryTextColor
            let labelColor = NightModeStyle.tertiaryTextColor

            for (index, hint) in hints.enumerated() {
                if index > 0 {
                    result.append(NSAttributedString(string: "   ", attributes: [.font: labelFont]))
                }
                result.append(NSAttributedString(string: hint.key, attributes: [
                    .font: keyFont,
                    .foregroundColor: keyColor,
                ]))
                result.append(NSAttributedString(string: " \(hint.action)", attributes: [
                    .font: labelFont,
                    .foregroundColor: labelColor,
                ]))
            }
            footerLabel.attributedStringValue = result
        }
    }

    private func activateIfControlReleased(_ flags: NSEvent.ModifierFlags) {
        guard window?.isVisible == true, case .heldControl = activationMode,
              !flags.contains(.control) else { return }
        activateHighlightedAndClose()
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        activateIfControlReleased(event.modifierFlags)
    }

    private func handlePaletteKeyEvent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 { close(); return true }
        if rightSplitShortcut?.matches(event: event) == true {
            activateHighlightedAndClose(splitLayout: .sideBySide); return true
        }
        if downSplitShortcut?.matches(event: event) == true {
            activateHighlightedAndClose(splitLayout: .stacked); return true
        }
        if event.keyCode == 48, modifiers.contains(.control), modifiers.isDisjoint(with: [.command, .option]) {
            advance(reverse: modifiers.contains(.shift)); return true
        }
        guard modifiers.isDisjoint(with: [.command, .option]) else { return false }
        switch Int(event.keyCode) {
        case 123, 126: advance(reverse: true); return true
        case 124, 125: advance(reverse: false); return true
        case 36, 76: activateHighlightedAndClose(); return true
        default: break
        }
        guard modifiers.isEmpty else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "h", "k": advance(reverse: true); return true
        case "j", "l": advance(reverse: false); return true
        default: return false
        }
    }

    @objc private func openClickedItem() {
        guard tableView.clickedRow >= 0 else { return }
        state.setHighlightedIndex(tableView.clickedRow)
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        activateHighlightedAndClose(splitLayout: modifiers.contains(.option) ? (modifiers.contains(.shift) ? .stacked : .sideBySide) : nil)
    }

    private static func duplicateTitles(in items: [OpenTabsPaletteItem]) -> Set<String> {
        var counts: [String: Int] = [:]
        for item in items where !item.isBlank {
            counts[item.title, default: 0] += 1
        }
        return Set(counts.compactMap { $0.value > 1 ? $0.key : nil })
    }

    func numberOfRows(in tableView: NSTableView) -> Int { state.items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("OpenTabsSwitcherRowView")
        let view = (tableView.makeView(withIdentifier: identifier, owner: self) as? OpenTabsSwitcherRowView)
            ?? {
                let cell = OpenTabsSwitcherRowView()
                cell.identifier = identifier
                return cell
            }()
        let item = state.items[row]
        view.configure(
            item: item,
            showsFolder: duplicateTitles.contains(item.title),
            isHighlighted: row == state.highlightedIndex
        )
        return view
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = OpenTabsSwitcherTableRowView()
        rowView.usesGlass = isGlassActive
        rowView.isHovered = row == hoveredRow
        return rowView
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isApplyingSelection else { return }
        state.setHighlightedIndex(tableView.selectedRow >= 0 ? tableView.selectedRow : nil)
        syncVisibleRowStates()
    }
}

#if DEBUG
extension OpenTabsPaletteController {
    var testingHighlightedIndex: Int? { state.highlightedIndex }
    var testingTableIsFirstResponder: Bool { window?.firstResponder === tableView }
    var testingSelectedItemCount: Int { tableView.selectedRowIndexes.count }
    var testingWindowIsVisible: Bool { window?.isVisible == true }
    var testingItems: [OpenTabsPaletteItem] { state.items }
    var testingSurfaceView: NSView { surfaceView }
    var testingFooterLabel: NSTextField { footerLabel }
    var testingSurfaceBackgroundColor: CGColor? { surfaceView.layer?.backgroundColor }
    func testingHandlePaletteKeyEvent(_ event: NSEvent) -> Bool { handlePaletteKeyEvent(event) }
    func testingHandleFlagsChanged(_ event: NSEvent) { handleFlagsChanged(event) }
    func testingClickItem(at index: Int) {
        state.setHighlightedIndex(index)
        activateHighlightedAndClose()
    }
}
#endif
