import AppKit

private final class SidebarToggleButton: NSButton {
    var contextMenu: (() -> NSMenu?)?
    var hoverChanged: ((Bool) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }
    override func mouseEntered(with event: NSEvent) { hoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged?(false) }

    override var alignmentRectInsets: NSEdgeInsets { .init() }

    init(identifier: String, symbol: String) {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self, userInfo: nil))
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
    private weak var owner: MainWindowController?
    private var anchors: [NSLayoutConstraint] = []
    private var tabsLeading: NSLayoutConstraint!
    private var arrangement: SidebarArrangement {
        SidebarArrangement(store: sidebar.documentStore, windowID: sidebar.windowID)
    }
    private let tabs: TitlebarTabsController
    private let sidebar: RightSidebarViewController
    private let documentsButton = SidebarToggleButton(identifier: "toggleDocumentSidebar", symbol: "sidebar.left")
    private let navigatorButton = SidebarToggleButton(identifier: "toggleRightSidebar", symbol: "sidebar.right")
    private let toolsClip = NSView()
    private let inset: CGFloat = 6

    var sidebarButtons: [NSButton] { [documentsButton, navigatorButton] }

    init(owner: MainWindowController, tabs: TitlebarTabsController, sidebar: RightSidebarViewController) {
        self.owner = owner
        self.tabs = tabs
        self.sidebar = sidebar
        super.init(frame: NSRect(x: 0, y: 0, width: 1, height: TabChrome.titlebarHeight))
        identifier = NSUserInterfaceItemIdentifier("titlebarChrome")
        documentsButton.target = owner
        documentsButton.action = #selector(MainWindowController.toggleDocumentSidebar)
        navigatorButton.target = owner
        navigatorButton.action = #selector(MainWindowController.toggleRightSidebar)

        documentsButton.contextMenu = { [weak self] in self?.documentsMenu() }
        navigatorButton.contextMenu = { [weak self] in self?.navigatorMenu() }
        documentsButton.hoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.owner?.hoverDocumentButton(self.documentsButton, hovered: hovered)
        }
        toolsClip.clipsToBounds = true
        toolsClip.isHidden = true
        addSubview(toolsClip)
        sidebar.setHeaderHost(toolsClip)
        addSubview(documentsButton)
        addSubview(navigatorButton)
        let strip = tabs.view
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)
        tabsLeading = strip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset)
        NSLayoutConstraint.activate([
            documentsButton.centerYAnchor.constraint(equalTo: navigatorButton.centerYAnchor),
            navigatorButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            tabsLeading,
            strip.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateToggles(mode: TabPresentationMode, leftVisible: Bool, rightVisible: Bool, overview: Bool) {
        documentsButton.isHidden = overview || mode == .horizontalTitlebar
        navigatorButton.isHidden = overview
        let layout = arrangement
        NSLayoutConstraint.deactivate(anchors)
        anchors = []
        for (button, side) in [(navigatorButton, layout.navigator), (documentsButton, layout.documents)] {
            let inner = layout.stacked && button === documentsButton
            let offset = inner ? TabChrome.toolbarButtonSize + 2 : 0
            if side == .left {
                anchors.append(button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + offset))
            } else {
                anchors.append(button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -offset))
            }
            let symbol = inner ? "rectangle.stack" : side == .left ? "sidebar.left" : "sidebar.right"
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        NSLayoutConstraint.activate(anchors)
        documentsButton.update(
            label: leftVisible
                ? L10n.text("Hide Document Sidebar", "隐藏文档侧栏")
                : L10n.text("Show Document Sidebar", "显示文档侧栏"),
            isVisible: leftVisible
        )
        navigatorButton.update(
            label: rightVisible
                ? L10n.text("Hide Navigator", "隐藏导航栏")
                : L10n.text("Show Navigator", "显示导航栏"),
            isVisible: rightVisible
        )
    }

    private func documentsMenu() -> NSMenu? {
        owner?.hideDocumentPreview()
        let menu = NSMenu()
        for (mode, label) in [(TabPresentationMode.verticalSidebar, L10n.text("Sidebar Tabs", "侧栏标签")),
                              (.horizontalTitlebar, L10n.text("Titlebar Tabs", "顶栏标签"))] {
            let item = menu.addItem(withTitle: label, action: #selector(selectPlacement(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            item.state = mode == sidebar.documentStore.tabPresentationMode(in: sidebar.windowID) ? .on : .off
            item.bind(mode == .verticalSidebar ? .useSidebarTabs : .useTitlebarTabs)
        }
        menu.addItem(.separator())
        let label = arrangement.documents == .left
            ? L10n.text("Move Tabs to Right", "将标签移到右侧")
            : L10n.text("Move Tabs to Left", "将标签移到左侧")
        menu.addItem(withTitle: label, action: #selector(moveDocuments), keyEquivalent: "")
            .bind(.moveTabsToOtherSide).target = self
        sidebar.documentStore.appConfiguration.arrange(menu, for: .documentsMenu)
        return menu.items.isEmpty ? nil : menu
    }

    private func navigatorMenu() -> NSMenu? {
        let menu = NSMenu()
        let session = sidebar.documentStore.activeSession(in: sidebar.windowID)
        let selected = sidebar.documentStore.rightSidebarMode(in: sidebar.windowID)
        for mode in RightSidebarMode.allCases {
            if let session, !mode.supports(session) { continue }
            let item = menu.addItem(withTitle: mode.label, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)
            item.tag = mode.rawValue
            item.target = self
            item.state = mode == selected ? .on : .off
            item.bind(mode.showCommand)
        }
        menu.addItem(.separator())
        let label = arrangement.navigator == .left
            ? L10n.text("Move Navigator to Right", "将导航栏移到右侧")
            : L10n.text("Move Navigator to Left", "将导航栏移到左侧")
        menu.addItem(withTitle: label, action: #selector(moveNavigator), keyEquivalent: "")
            .bind(.moveNavigatorToOtherSide).target = self
        sidebar.documentStore.appConfiguration.arrange(menu, for: .navigatorMenu)
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func selectPlacement(_ item: NSMenuItem) {
        if let mode = item.representedObject as? TabPresentationMode { owner?.chooseTabPresentationMode(mode) }
    }

    @objc private func moveDocuments() {
        owner?.performWindowCommand(.moveTabsToOtherSide)
    }

    @objc private func moveNavigator() {
        owner?.performWindowCommand(.moveNavigatorToOtherSide)
    }

    @objc private func selectMode(_ item: NSMenuItem) {
        guard let mode = RightSidebarMode(rawValue: item.tag) else { return }
        owner?.performWindowCommand(mode.showCommand)
    }

    func refreshChromeColors() {
        documentsButton.refreshChromeColors()
        navigatorButton.refreshChromeColors()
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
        let layout = arrangement
        let onLeft = layout.navigator == .left
        let toolsInset = TabChrome.toolbarButtonSize + inset
        let pane = sidebar.view
        let count = CGFloat(RightSidebarMode.allCases.count)
        let frame = pane.window === window ? pane.convert(pane.bounds, to: self) : .zero
        let start = inset + toolsInset
        let available = frame.maxX - start - inset
        let separate = fullscreen || layout.stacked || (onLeft && available < count * 34)
        sidebar.setHeaderHost(separate ? nil : toolsClip)
        var leading = onLeft ? start : inset
        var end = bounds.width - (onLeft ? inset : toolsInset)
        if separate {
            toolsClip.isHidden = true
            sidebar.setHeaderWidth(count * min(44, floor(pane.bounds.width / count)))
        } else if onLeft {
            let visible = pane.visibleRect.intersection(pane.bounds)
            let width = count * min(44, floor(available / count))
            let x = max(start, floor(frame.midX - width / 2))
            sidebar.setHeaderWidth(width)
            toolsClip.frame = NSRect(x: x, y: navigatorButton.frame.minY, width: width, height: TabChrome.toolbarButtonSize)
            toolsClip.isHidden = pane.isHiddenOrHasHiddenAncestor || visible.isEmpty
            toolsClip.alphaValue = visible.width / frame.width
            if !toolsClip.isHidden { leading = frame.maxX + inset }
        } else {
            end = layoutTrailingTools(endingAt: end)
        }
        if tabsLeading.constant != leading { tabsLeading.constant = leading }
        tabs.setAvailableSize(width: end - leading, height: bounds.height)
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

    private func layoutTrailingTools(endingAt end: CGFloat) -> CGFloat {
        let pane = sidebar.view
        let count = CGFloat(RightSidebarMode.allCases.count)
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
        toolsClip.frame = NSRect(x: start, y: navigatorButton.frame.minY, width: clipWidth, height: navigatorButton.frame.height)
        toolsClip.alphaValue = visible.width / frame.width
        toolsClip.isHidden = clipWidth == 0
        return min(end, min(frame.minX, start) - inset)
    }
}
