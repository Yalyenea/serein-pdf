import AppKit

final class SettingsCategoryButton: NSButton {
    var usesGlass = false
    override var alignmentRectInsets: NSEdgeInsets { .init() }
    private var hoverTracking: NSTrackingArea?
    private(set) var isHovered = false
    private var showsKeyboardFocus = false
    var ruleColor: NSColor = .clear

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        hoverTracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        SettingsChrome.apply(to: self)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        SettingsChrome.apply(to: self)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        showsKeyboardFocus = NSApp.currentEvent?.type == .keyDown && window?.keyViewSelectionDirection != .directSelection
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        showsKeyboardFocus = false
        needsDisplay = true
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if state == .on && !usesGlass {
            ruleColor.setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: TabChrome.ruleThickness, height: bounds.height))
        }
        if showsKeyboardFocus, window?.isKeyWindow == true, let color = contentTintColor {
            color.withAlphaComponent(0.7).setStroke()
            let radius = usesGlass ? TabChrome.glassRadius : 0
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 1.75), xRadius: radius, yRadius: radius)
            outline.lineWidth = 1.5
            outline.stroke()
        }
    }
}

enum SettingsPage: Int, CaseIterable {
    case general, appearance, reading, layout, tools, library, shortcuts

    var title: String {
        switch self {
        case .general: L10n.text("General", "通用")
        case .appearance: L10n.text("Appearance", "外观")
        case .reading: L10n.text("Reading", "阅读")
        case .layout: L10n.text("Layout", "布局")
        case .tools: L10n.text("Tools & Menus", "工具与菜单")
        case .library: L10n.text("Library", "资料库")
        case .shortcuts: L10n.text("Shortcuts", "快捷键")
        }
    }

    private var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .reading: "book"
        case .layout: "sidebar.left"
        case .tools: "wrench.and.screwdriver"
        case .library: "folder"
        case .shortcuts: "keyboard"
        }
    }

    var sidebarIcon: NSImage {
        let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!
        // Give each symbol the same column and inset; their natural widths vary.
        let icon = NSImage(size: NSSize(width: 36, height: 20), flipped: false) { bounds in
            let size = symbol.size
            symbol.draw(at: NSPoint(x: 18 - size.width / 2, y: bounds.midY - size.height / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        icon.isTemplate = true
        return icon
    }
}

/// Hosts the persistent navigation and a single visible settings page.
final class SettingsWorkspaceView: NSView {
    var onSelect: ((SettingsPage) -> Void)?
    var usesGlass: Bool { sidebar.usesWindowMaterial }
    private let material = ReaderWindowMaterial(frame: .zero)
    private let sidebar = SidebarMaterialView()
    private let navigation = NSStackView()
    private let navigationHost = NSView()
    private let divider = NSView()
    private let detail = WorkspacePanelView(frame: .zero)
    private let pageTitle = NSTextField(labelWithString: "")
    private let body = NSView()
    private var pages: [SettingsPage: NSView] = [:]
    private var buttons: [SettingsPage: SettingsCategoryButton] = [:]
    private var panelEdges: [NSLayoutConstraint] = []
    private var glassSelection: NSView?
    private weak var selectedButton: SettingsCategoryButton?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("settingsRoot")
        sidebar.identifier = .init("settingsSidebar")
        sidebar.allowsWindowDragFromBackground = true
        divider.identifier = .init("settingsDivider")
        detail.identifier = .init("settingsDetail")
        pageTitle.identifier = .init("settingsPageTitle")
        pageTitle.font = .systemFont(ofSize: 19, weight: .semibold)

        for component in [material, sidebar, divider, detail] {
            component.translatesAutoresizingMaskIntoConstraints = false
            addSubview(component)
        }
        for component in [pageTitle, body] {
            component.translatesAutoresizingMaskIntoConstraints = false
            detail.addSubview(component)
        }
        buildNavigation()

        panelEdges = [
            detail.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            detail.topAnchor.constraint(equalTo: topAnchor),
            trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            bottomAnchor.constraint(equalTo: detail.bottomAnchor),
        ]
        let availableWidth = body.widthAnchor.constraint(equalTo: detail.widthAnchor, constant: -48)
        availableWidth.priority = .defaultHigh
        NSLayoutConstraint.activate(panelEdges + [
            material.leadingAnchor.constraint(equalTo: leadingAnchor),
            material.trailingAnchor.constraint(equalTo: trailingAnchor),
            material.topAnchor.constraint(equalTo: topAnchor),
            material.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 172),
            divider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: sidebar.topAnchor),
            divider.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 0.5),
            pageTitle.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            pageTitle.topAnchor.constraint(equalTo: detail.topAnchor, constant: 15),
            body.centerXAnchor.constraint(equalTo: detail.centerXAnchor),
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 820),
            body.widthAnchor.constraint(lessThanOrEqualTo: detail.widthAnchor, constant: -48),
            availableWidth,
            body.topAnchor.constraint(equalTo: pageTitle.bottomAnchor, constant: 15),
            body.bottomAnchor.constraint(equalTo: detail.bottomAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildNavigation() {
        navigationHost.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(navigationHost)
        navigation.translatesAutoresizingMaskIntoConstraints = false
        navigationHost.addSubview(navigation)
        navigation.orientation = .vertical
        navigation.alignment = .leading
        navigation.spacing = 2
        for page in SettingsPage.allCases {
            let button = SettingsCategoryButton(title: page.title, target: self, action: #selector(choosePage(_:)))
            button.tag = page.rawValue
            button.identifier = .init("settingsNav.\(page)")
            button.image = page.sidebarIcon
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.alignment = .left
            button.isBordered = false
            button.focusRingType = .none
            button.bezelStyle = .regularSquare
            button.font = .systemFont(ofSize: 13)
            button.setButtonType(.pushOnPushOff)
            button.setAccessibilityLabel(page.title)
            navigation.addArrangedSubview(button)
            button.heightAnchor.constraint(equalToConstant: TabChrome.sidebarRowHeight).isActive = true
            button.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
            buttons[page] = button
        }
        NSLayoutConstraint.activate([
            navigationHost.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 7),
            navigationHost.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -7),
            navigationHost.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor, constant: 6),
            navigation.leadingAnchor.constraint(equalTo: navigationHost.leadingAnchor),
            navigation.trailingAnchor.constraint(equalTo: navigationHost.trailingAnchor),
            navigation.topAnchor.constraint(equalTo: navigationHost.topAnchor),
            navigation.bottomAnchor.constraint(equalTo: navigationHost.bottomAnchor),
        ])
    }

    func install(_ pages: [SettingsPage: NSView]) {
        self.pages = pages
        for page in SettingsPage.allCases {
            guard let pane = pages[page] else { continue }
            pane.translatesAutoresizingMaskIntoConstraints = false
            pane.isHidden = page != .general
            body.addSubview(pane)
            NSLayoutConstraint.activate([
                pane.leadingAnchor.constraint(equalTo: body.leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: body.trailingAnchor),
                pane.topAnchor.constraint(equalTo: body.topAnchor),
                pane.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            ])
        }
    }

    func updateLayout(_ layout: AppConfiguration.Layout) {
        let style = layout.paneStyle
        panelEdges.forEach { $0.constant = style.panelInset }
        detail.apply(style)
        divider.isHidden = style == .comfortable
        if sidebar.usesWindowMaterial != layout.usesGlass {
            material.isHidden = !layout.usesGlass
            sidebar.usesWindowMaterial = layout.usesGlass
            for button in buttons.values { button.usesGlass = layout.usesGlass }
            updateSelection()
            SettingsChrome.apply(to: self)
        }
    }

    @objc private func choosePage(_ sender: NSButton) {
        if let page = SettingsPage(rawValue: sender.tag) { onSelect?(page) }
    }

    func select(_ page: SettingsPage) {
        guard let button = buttons[page] else { return }
        if window?.firstResponder is SettingsCategoryButton, selectedButton !== button {
            window?.makeFirstResponder(button)
        }
        for (item, pane) in pages {
            if item != page, !pane.isHidden,
               let responder = window?.firstResponder as? NSView, responder.isDescendant(of: pane) {
                window?.makeFirstResponder(button)
            }
            pane.isHidden = item != page
        }
        pageTitle.stringValue = page.title
        selectedButton?.state = .off
        button.state = .on
        selectedButton = button
        updateSelection()
    }

    private func updateSelection() {
        glassSelection?.removeFromSuperview()
        glassSelection = nil
        if #available(macOS 26, *), let selectedButton, selectedButton.usesGlass {
            glassSelection = NSGlassEffectView.selection(in: navigationHost, alignedWith: selectedButton,
                                                         identifier: "settingsSelectionGlass")
        }
        SettingsChrome.apply(to: sidebar)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if window != nil { SettingsChrome.apply(to: self) }
    }
}
