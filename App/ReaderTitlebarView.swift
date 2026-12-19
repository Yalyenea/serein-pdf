import AppKit

private final class SidebarToggleButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { .init() }

    init(identifier: String, symbol: String) {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: TabChrome.toolbarButtonSize),
            heightAnchor.constraint(equalToConstant: TabChrome.toolbarButtonSize),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(label: String, isVisible: Bool) {
        toolTip = label
        setAccessibilityLabel(label)
        setAccessibilityValue(isVisible ? 1 : 0)
        refreshChromeColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    func refreshChromeColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            contentTintColor = NightModeStyle.secondaryTextColor
        }
    }
}

/// The accessory owns the buttons and the space shared by tabs and sidebar tools.
final class ReaderTitlebarView: NSView {
    private let tabs: TitlebarTabsController
    private let sidebar: RightSidebarViewController
    private let leftButton = SidebarToggleButton(identifier: "toggleDocumentSidebar", symbol: "sidebar.left")
    private let rightButton = SidebarToggleButton(identifier: "toggleRightSidebar", symbol: "sidebar.right")
    private let toolsClip = NSView()
    private let inset: CGFloat = 6

    var sidebarButtons: [NSButton] { [leftButton, rightButton] }

    init(owner: MainWindowController, tabs: TitlebarTabsController, sidebar: RightSidebarViewController) {
        self.tabs = tabs
        self.sidebar = sidebar
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: TabChrome.titlebarHeight))
        identifier = NSUserInterfaceItemIdentifier("titlebarChrome")
        leftButton.target = owner
        leftButton.action = #selector(MainWindowController.toggleDocumentSidebar)
        rightButton.target = owner
        rightButton.action = #selector(MainWindowController.toggleRightSidebar)

        toolsClip.clipsToBounds = true
        toolsClip.isHidden = true
        addSubview(toolsClip)
        sidebar.setHeaderHost(toolsClip)
        addSubview(leftButton)
        addSubview(rightButton)
        let strip = tabs.view
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)
        NSLayoutConstraint.activate([
            leftButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            leftButton.centerYAnchor.constraint(equalTo: rightButton.centerYAnchor),
            rightButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            rightButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            strip.leadingAnchor.constraint(equalTo: leftButton.leadingAnchor),
            strip.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateToggles(mode: TabPresentationMode, leftVisible: Bool, rightVisible: Bool) {
        leftButton.isHidden = mode == .horizontalTitlebar
        leftButton.update(
            label: leftVisible
                ? L10n.text("Hide Document Sidebar", "隐藏文档侧栏")
                : L10n.text("Show Document Sidebar", "显示文档侧栏"),
            isVisible: leftVisible
        )
        rightButton.update(
            label: rightVisible
                ? L10n.text("Hide Right Sidebar", "隐藏右侧栏")
                : L10n.text("Show Right Sidebar", "显示右侧栏"),
            isVisible: rightVisible
        )
    }

    func refreshChromeColors() {
        leftButton.refreshChromeColors()
        rightButton.refreshChromeColors()
    }

    override func layout() {
        super.layout()
        updateLayout()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard hit === self, tabs.view.isHidden, let superview, let window, !window.styleMask.contains(.fullScreen),
              let content = window.contentView else { return hit }
        // Returning nil leaves the accessory's container in front of the PDF.
        return content.hitTest(superview.convert(point, to: content.superview))
    }

    func updateLayout() {
        guard let window, !isHidden, bounds.width > 0 else { return }
        let fullscreen = window.styleMask.contains(.fullScreen)
        alignWindowButtons()
        sidebar.setHeaderHost(fullscreen ? nil : toolsClip)
        let toolsEnd = bounds.width - TabChrome.toolbarButtonSize - inset
        let tabsEnd = layoutTools(endingAt: toolsEnd, fullscreen: fullscreen)
        tabs.setAvailableSize(width: tabsEnd - inset, height: bounds.height)
    }

    // AppKit resets the button frames on resize and title changes. Move the group as one.
    func alignWindowButtons() {
        guard let window, !isHidden, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton), close.window === window else { return }
        let centerInset = (bounds.height + TabChrome.headerSpacing) / 2
        let frame = close.convert(close.bounds, to: nil)
        let dx = centerInset - frame.midX
        let dy = window.frame.height - centerInset - frame.midY
        guard dx != 0 || dy != 0 else { return }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type), let parent = button.superview else { continue }
            let target = button.convert(button.bounds, to: nil).offsetBy(dx: dx, dy: dy)
            button.setFrameOrigin(parent.convert(target, from: nil).origin)
        }
    }

    private func layoutTools(endingAt end: CGFloat, fullscreen: Bool) -> CGFloat {
        let pane = sidebar.view
        let count = CGFloat(RightSidebarMode.allCases.count)
        if fullscreen {
            toolsClip.isHidden = true
            sidebar.setHeaderWidth(count * min(44, floor(pane.bounds.width / count)))
            return end
        }

        // A collapsed split item can retain a full frame at x = 0. Only its
        // visible portion belongs in the titlebar, including during reversals.
        let visible = pane.visibleRect.intersection(pane.bounds)
        guard !pane.isHiddenOrHasHiddenAncestor, !visible.isEmpty else {
            toolsClip.isHidden = true
            return end
        }
        let frame = pane.convert(pane.bounds, to: self)
        let travel = frame.width - visible.width
        let expandedLeft = frame.minX - travel
        let midpoint = expandedLeft + frame.width / 2
        let centeredWidth = 2 * (end - midpoint)
        let width = count * min(44, max(34, floor(centeredWidth / count)))
        let centered = floor(midpoint - width / 2)
        let start = min(centered, end - width) + travel
        let clipWidth = min(width, max(0, end - start))
        sidebar.setHeaderWidth(width)
        toolsClip.frame = NSRect(x: start, y: rightButton.frame.minY, width: clipWidth, height: rightButton.frame.height)
        toolsClip.alphaValue = visible.width / frame.width
        toolsClip.isHidden = clipWidth == 0
        return min(end, min(frame.minX, start) - inset)
    }
}
