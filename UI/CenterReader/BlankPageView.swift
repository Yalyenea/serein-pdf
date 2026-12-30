import AppKit

final class BlankPageView: NSView {
    enum Action: Equatable {
        case open, recent, file(URL)
    }

    var onAction: ((Action) -> Void)?
    let wordmark = SereinWordmarkView()
    private let openButton = BlankPageButton(action: .open)
    private let recentButton = BlankPageButton(action: .recent)
    private let scroll = NSScrollView()
    private let list = ListView()
    private var files: [BlankPageButton] = []
    private(set) var selectedIndex: Int?

    private final class ListView: NSView {
        override var isFlipped: Bool { true }
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wordmark.setAccessibilityElement(false)
        addSubview(wordmark)
        for button in [openButton, recentButton] {
            button.target = self
            button.action = #selector(activate)
            addSubview(button)
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    @objc private func activate(_ sender: BlankPageButton) {
        onAction?(sender.command)
    }

    func update(configuration: AppConfiguration, recentURLs: [URL]) {
        let reader = configuration.reader
        let urls = reader.showBlankPageActions ? Array(recentURLs.prefix(reader.blankPageRecentCount)) : []
        openButton.isHidden = !reader.showBlankPageActions
        wordmark.fitsInk = reader.showBlankPageActions
        openButton.configureAction(
            L10n.text("Open PDF", "打开 PDF"),
            shortcut: KeyboardShortcut(key: "o", modifiers: [.command])
        )
        recentButton.isHidden = urls.isEmpty
        scroll.isHidden = urls.isEmpty
        let shortcut = configuration.shortcuts.bindings[.showRecentFilesPalette]
        recentButton.configureAction(
            L10n.text("Recent PDFs", "最近打开"),
            shortcut: shortcut
        )

        let duplicateNames = Set(
            Dictionary(grouping: urls, by: \.lastPathComponent)
                .filter { $0.value.count > 1 }
                .keys
        )
        let folderLabels = Self.conciseFolderLabels(for: urls)
        if files.map(\.command) != urls.map(Action.file) {
            files.forEach { $0.removeFromSuperview() }
            files = urls.map { url in
                let button = BlankPageButton(action: .file(url))
                button.target = self
                button.action = #selector(activate)
                list.addSubview(button)
                return button
            }
            selectedIndex = nil
            list.scroll(.zero)
        }
        for button in files {
            if case .file(let url) = button.command {
                let isDuplicate = duplicateNames.contains(url.lastPathComponent)
                button.configureFileFolder(folderLabels[url] ?? url.deletingLastPathComponent().lastPathComponent,
                                           alwaysVisible: isDuplicate)
            }
        }
        applySelectionState()
        refreshTheme()
        needsLayout = true
    }

    /// Produces short, readable folder hints (e.g. `Downloads` or `Research/Notes` when parent names collide).
    private static func conciseFolderLabels(for urls: [URL]) -> [URL: String] {
        let parents = urls.map { url -> (url: URL, components: [String]) in
            let dir = url.deletingLastPathComponent()
            let abbreviated = (dir.path as NSString).abbreviatingWithTildeInPath
            let parts = abbreviated.split(separator: "/").map(String.init)
            return (url, parts)
        }
        var labels: [URL: String] = [:]
        let byFilename = Dictionary(grouping: parents, by: { $0.url.lastPathComponent })
        for (_, group) in byFilename {
            if group.count == 1, let entry = group.first {
                labels[entry.url] = entry.components.last ?? ""
                continue
            }
            // Increase trailing path depth only until duplicate filenames become distinguishable.
            var depth = 1
            while depth <= 3 {
                let candidates = group.map { entry in
                    entry.components.suffix(depth).joined(separator: "/")
                }
                if Set(candidates).count == group.count || depth == 3 {
                    for (entry, label) in zip(group, candidates) {
                        labels[entry.url] = label
                    }
                    break
                }
                depth += 1
            }
        }
        return labels
    }

    func refreshTheme() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            wordmark.textColor = NightModeStyle.secondaryTextColor.withAlphaComponent(openButton.isHidden ? 0.14 : 0.15)
            if let backdrop = ThemeHexColor(color: NightModeStyle.readerBackdropColor) {
                scroll.verticalScroller?.knobStyle = backdrop.components.luminance <= 0.179 ? .light : .dark
            }
            for button in [openButton, recentButton] + files { button.refreshTheme() }
        }
    }

    @discardableResult
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard !isHidden, !openButton.isHidden, !files.isEmpty,
              event.type == .keyDown,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return false
        }
        switch event.keyCode {
        case 125: // Down arrow
            let next = selectedIndex.map { ($0 + 1) % files.count } ?? 0
            selectFile(at: next)
            return true
        case 126: // Up arrow
            let previous = selectedIndex.map { ($0 - 1 + files.count) % files.count } ?? (files.count - 1)
            selectFile(at: previous)
            return true
        case 36, 76: // Return / Enter
            guard let index = selectedIndex, files.indices.contains(index) else { return false }
            onAction?(files[index].command)
            return true
        case 53: // Escape
            guard selectedIndex != nil else { return false }
            selectFile(at: nil)
            return true
        default:
            return false
        }
    }

    private func selectFile(at index: Int?) {
        selectedIndex = index
        applySelectionState()
        if let index, files.indices.contains(index) {
            list.scrollToVisible(files[index].frame)
        }
    }

    private func applySelectionState() {
        for (index, button) in files.enumerated() {
            button.isKeyboardSelected = (index == selectedIndex)
        }
    }

    override func layout() {
        super.layout()
        guard !openButton.isHidden else {
            wordmark.frame = bounds
            return
        }

        let horizontalMargin: CGFloat = bounds.width < 340 ? 20 : 32
        let columnWidth = floor(min(284, max(0, bounds.width - horizontalMargin * 2)))
        let logoWidth = floor(min(220, max(108, columnWidth * 0.78), max(108, bounds.height * 0.30)))
        let logoHeight = SereinWordmarkView.height(forWidth: logoWidth)

        let isCompactHeight = bounds.height < 210
        let actionHeight: CGFloat = isCompactHeight ? 24 : 27
        let actionGap: CGFloat = isCompactHeight ? 2 : 3
        let rowHeight: CGFloat = isCompactHeight ? 24 : 26
        let listHeight = CGFloat(files.count) * rowHeight

        let logoToActionsGap: CGFloat = isCompactHeight ? 8 : floor(min(24, max(14, (bounds.height - 180) * 0.05)))
        let actionsHeight = files.isEmpty ? actionHeight : (actionHeight * 2 + actionGap)
        let actionsToListGap: CGFloat = files.isEmpty ? 0 : (isCompactHeight ? 10 : 20)
        let headerHeight = logoHeight + logoToActionsGap + actionsHeight + actionsToListGap

        let availableListHeight = max(0, bounds.height - headerHeight - (isCompactHeight ? 8 : 24))
        let maxVisibleRows = floor(availableListHeight / rowHeight)
        let visibleListHeight = min(listHeight, maxVisibleRows * rowHeight)
        let totalHeight = headerHeight + visibleListHeight
        let verticalBias: CGFloat = bounds.height > totalHeight + 80 ? 0.45 : 0.5
        let top = max(isCompactHeight ? 4 : 12, floor((bounds.height - totalHeight) * verticalBias))

        let columnX = floor(bounds.midX - columnWidth / 2)
        wordmark.frame = NSRect(x: floor(bounds.midX - logoWidth / 2), y: top, width: logoWidth, height: logoHeight)

        let firstActionY = wordmark.frame.maxY + logoToActionsGap
        if files.isEmpty {
            let width = min(columnWidth, max(144, openButton.intrinsicActionWidth))
            openButton.frame = NSRect(x: floor(bounds.midX - width / 2), y: firstActionY, width: width, height: actionHeight)
        } else {
            // Equal-width centered two-row block aligned strictly with the recent list column below.
            openButton.frame = NSRect(x: columnX, y: firstActionY, width: columnWidth, height: actionHeight)
            recentButton.frame = NSRect(x: columnX, y: openButton.frame.maxY + actionGap, width: columnWidth, height: actionHeight)

            scroll.frame = NSRect(x: columnX, y: recentButton.frame.maxY + actionsToListGap, width: columnWidth, height: visibleListHeight)
            list.frame = NSRect(x: 0, y: 0, width: columnWidth, height: listHeight)
            for (index, button) in files.enumerated() {
                button.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: columnWidth, height: rowHeight)
            }
        }
    }
}

final class BlankPageButton: NSButton {
    let command: BlankPageView.Action
    private let name = NSTextField(labelWithString: "")
    private var folder: NSTextField?
    private var keys: ShortcutSequenceView?
    private var binding: KeyboardShortcut?
    private var hoverTracking: NSTrackingArea?
    private(set) var intrinsicActionWidth: CGFloat = 0
    private(set) var showsFolderAlways = false
    var isKeyboardSelected = false {
        didSet { if oldValue != isKeyboardSelected { refreshTheme(); needsLayout = true; needsDisplay = true } }
    }
    private var hovered = false {
        didSet { if oldValue != hovered { refreshTheme(); needsLayout = true; needsDisplay = true } }
    }

    init(action: BlankPageView.Action) {
        command = action
        super.init(frame: .zero)
        title = ""
        isBordered = false
        focusRingType = .none
        refusesFirstResponder = true
        name.lineBreakMode = .byTruncatingMiddle
        name.maximumNumberOfLines = 1
        addSubview(name)

        if case .file(let url) = action {
            name.font = .systemFont(ofSize: 13, weight: .regular)
            name.stringValue = url.lastPathComponent
            let folder = NSTextField(labelWithString: url.deletingLastPathComponent().lastPathComponent)
            self.folder = folder
            folder.font = .systemFont(ofSize: 11.5)
            folder.lineBreakMode = .byTruncatingHead
            folder.maximumNumberOfLines = 1
            folder.alignment = .right
            folder.isHidden = true
            addSubview(folder)
            setAccessibilityLabel(name.stringValue)
            setAccessibilityHelp(url.path)
            toolTip = url.path
        } else {
            name.font = .systemFont(ofSize: 13, weight: .regular)
            let keys = ShortcutSequenceView(compact: true)
            self.keys = keys
            addSubview(keys)
            NSLayoutConstraint.activate([
                keys.trailingAnchor.constraint(equalTo: trailingAnchor),
                keys.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .inVisibleRect, .activeInActiveApp],
            owner: self,
            userInfo: nil
        )
        hoverTracking = area
        addTrackingArea(area)
    }

    func configureAction(_ title: String, shortcut: KeyboardShortcut?) {
        if let keys, name.stringValue != title || binding != shortcut {
            setAccessibilityLabel(title)
            name.stringValue = title
            binding = shortcut
            keys.configure(sequences: shortcut.map { [KeyboardShortcutSequence([$0])] } ?? [])
        }
        let keyWidth = binding == nil ? 0 : (24 + ceil(keys?.fittingSize.width ?? 0))
        intrinsicActionWidth = ceil(name.fittingSize.width) + keyWidth
        needsLayout = true
    }

    func configureFileFolder(_ label: String, alwaysVisible: Bool) {
        folder?.stringValue = label
        if showsFolderAlways != alwaysVisible {
            showsFolderAlways = alwaysVisible
        }
        refreshTheme()
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func viewDidHide() {
        super.viewDidHide()
        hovered = false
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }

    func refreshTheme() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let primary = NightModeStyle.primaryTextColor
            let secondary = NightModeStyle.secondaryTextColor
            let active = hovered || isKeyboardSelected
            if let folder {
                let showFolder = (active || showsFolderAlways) && !folder.stringValue.isEmpty
                name.textColor = primary
                name.alphaValue = active ? 0.98 : 0.62
                folder.textColor = secondary
                folder.alphaValue = active ? 0.68 : 0.44
                folder.isHidden = !showFolder
            } else {
                name.textColor = primary
                name.alphaValue = active ? 0.98 : 0.68
                keys?.refreshChromeColors(active ? primary.withAlphaComponent(0.76) : secondary.withAlphaComponent(0.52))
                keys?.alphaValue = 1
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if folder != nil, isKeyboardSelected {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                NightModeStyle.selectedChromeBackgroundColor.setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 5, yRadius: 5).fill()
            }
        }
        super.draw(dirtyRect)
    }

    override func layout() {
        super.layout()
        let midY = bounds.midY
        if let folder {
            if !folder.isHidden, bounds.width >= 180 {
                let maxFolderWidth = min(104, floor(bounds.width * 0.36))
                let folderWidth = min(ceil(folder.fittingSize.width) + 2, maxFolderWidth)
                let folderX = bounds.width - folderWidth
                let nameWidth = max(0, folderX - 10)
                name.frame = NSRect(x: -2, y: floor(midY - 9), width: nameWidth + 2, height: 18)
                folder.frame = NSRect(x: folderX, y: floor(midY - 8), width: folderWidth, height: 16)
            } else {
                name.frame = NSRect(x: -2, y: floor(midY - 9), width: bounds.width + 2, height: 18)
            }
        } else {
            let keyWidth: CGFloat = (keys != nil && binding != nil) ? ceil(keys!.fittingSize.width) : 0
            let keySpace: CGFloat = keyWidth > 0 ? keyWidth + 12 : 0
            let nameWidth = max(0, bounds.width - keySpace)
            name.frame = NSRect(x: -2, y: floor(midY - 9), width: nameWidth + 2, height: 18)
        }
    }
}
