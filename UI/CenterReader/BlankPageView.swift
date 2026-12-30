import AppKit

final class BlankPageView: NSView {
    enum Action: Equatable {
        case open, recent, file(URL)
    }

    var onAction: ((Action) -> Void)?
    let wordmark = SereinWordmarkView()
    private let open = BlankPageButton(action: .open)
    private let recent = BlankPageButton(action: .recent)
    private let scroll = NSScrollView()
    private let list = ListView()
    private var files: [BlankPageButton] = []

    private final class ListView: NSView {
        override var isFlipped: Bool { true }
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wordmark.setAccessibilityElement(false)
        addSubview(wordmark)
        for button in [open, recent] {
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

    @objc private func activate(_ sender: BlankPageButton) {
        onAction?(sender.command)
    }

    func update(configuration: AppConfiguration, recentURLs: [URL]) {
        let reader = configuration.reader
        let urls = reader.showBlankPageActions ? Array(recentURLs.prefix(reader.blankPageRecentCount)) : []
        open.isHidden = !reader.showBlankPageActions
        wordmark.fitsInk = reader.showBlankPageActions
        open.configure(L10n.text("Open PDF", "打开 PDF"), shortcut: KeyboardShortcut(key: "o", modifiers: [.command]))
        recent.isHidden = urls.isEmpty
        scroll.isHidden = urls.isEmpty
        let shortcut = configuration.shortcuts.bindings[.showRecentFilesPalette]
        recent.configure(L10n.text("Recent PDFs", "最近打开"), shortcut: shortcut)
        if files.map(\.command) != urls.map(Action.file) {
            files.forEach { $0.removeFromSuperview() }
            files = urls.map { url in
                let button = BlankPageButton(action: .file(url))
                button.target = self
                button.action = #selector(activate)
                list.addSubview(button)
                return button
            }
            list.scroll(.zero)
        }
        refreshTheme()
        needsLayout = true
    }

    func refreshTheme() {
        wordmark.textColor = NightModeStyle.secondaryTextColor.withAlphaComponent(open.isHidden ? 0.14 : 0.20)
        for button in [open, recent] + files { button.refreshTheme() }
    }

    override func layout() {
        super.layout()
        guard !open.isHidden else {
            wordmark.frame = bounds
            return
        }
        let logoWidth = floor(min(424, max(0, bounds.width - 32), max(268, bounds.height * 0.68)))
        let logoHeight = SereinWordmarkView.height(forWidth: logoWidth)
        let width = max(0, min(284, logoWidth - 16))
        let rowHeight: CGFloat = 24
        let listHeight = CGFloat(files.count) * rowHeight
        let gap = floor(min(28, max(6, (bounds.height - 160) / 10)))
        let headerHeight = logoHeight + gap + 28 + (files.isEmpty ? 0 : min(10, floor(gap / 2)))
        let rows = floor(max(0, bounds.height - headerHeight - 4) / rowHeight)
        let visible = min(listHeight, rows * rowHeight)
        let top = floor((bounds.height - headerHeight - visible) / 2)
        wordmark.frame = NSRect(x: floor(bounds.midX - logoWidth / 2), y: top, width: logoWidth, height: logoHeight)

        let x = floor(bounds.midX - width / 2)
        let y = wordmark.frame.maxY + gap
        let openX = files.isEmpty ? floor(bounds.midX - open.contentWidth / 2) : x
        open.frame = NSRect(x: openX, y: y, width: open.contentWidth, height: 28)
        recent.frame = NSRect(x: x + width - recent.contentWidth, y: y, width: recent.contentWidth, height: 28)
        scroll.frame = NSRect(x: x, y: top + headerHeight, width: width, height: visible)
        list.frame = NSRect(x: 0, y: 0, width: width, height: listHeight)
        for (index, button) in files.enumerated() {
            button.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: width, height: rowHeight)
        }
    }
}

final class BlankPageButton: NSButton {
    let command: BlankPageView.Action
    private let name = NSTextField(labelWithString: "")
    private var folder: NSTextField?
    private var keys: ShortcutSequenceView?
    private var binding: KeyboardShortcut?
    private(set) var contentWidth: CGFloat = 0
    private var hovered = false {
        didSet { if oldValue != hovered { refreshTheme(); needsLayout = true } }
    }

    init(action: BlankPageView.Action) {
        command = action
        super.init(frame: .zero)
        title = ""
        isBordered = false
        name.lineBreakMode = .byTruncatingMiddle
        addSubview(name)
        if case .file(let url) = action {
            name.font = .systemFont(ofSize: 13)
            let path = url.deletingLastPathComponent().path as NSString
            let folder = NSTextField(labelWithString: path.abbreviatingWithTildeInPath)
            self.folder = folder
            name.stringValue = url.lastPathComponent
            folder.font = .systemFont(ofSize: 12)
            folder.lineBreakMode = .byTruncatingMiddle
            addSubview(folder)
            setAccessibilityLabel(name.stringValue)
            setAccessibilityHelp(url.path)
            toolTip = url.path
        } else {
            name.font = .systemFont(ofSize: 13, weight: .medium)
            let keys = ShortcutSequenceView(compact: true)
            self.keys = keys
            addSubview(keys)
            NSLayoutConstraint.activate([
                keys.trailingAnchor.constraint(equalTo: trailingAnchor),
                keys.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInActiveApp],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ title: String, shortcut: KeyboardShortcut?) {
        guard let keys, name.stringValue != title || binding != shortcut else { return }
        setAccessibilityLabel(title)
        name.stringValue = title
        binding = shortcut
        keys.configure(sequences: shortcut.map { [KeyboardShortcutSequence([$0])] } ?? [])
        contentWidth = ceil(name.fittingSize.width) + (shortcut == nil ? 0 : 8 + ceil(keys.fittingSize.width))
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
        let ink = NightModeStyle.primaryTextColor
        name.textColor = ink
        name.alphaValue = hovered ? 1 : (folder == nil ? 0.65 : 0.54)
        keys?.refreshChromeColors(ink)
        keys?.alphaValue = hovered ? 0.78 : 0.43
        folder?.textColor = ink
        folder?.alphaValue = 0.58
        folder?.isHidden = !hovered
    }

    override func layout() {
        super.layout()
        let y = floor(bounds.midY - 9)
        let reserve = folder != nil && hovered ? min(116, bounds.width * 0.44) : 0
        let width = min(ceil(name.fittingSize.width) + 4, max(0, bounds.width - reserve))
        name.frame = NSRect(x: -2, y: y, width: width, height: 18)
        let start = name.frame.maxX + 8
        folder?.frame = NSRect(x: start, y: y + 1, width: max(0, bounds.width - start), height: 17)
    }
}
