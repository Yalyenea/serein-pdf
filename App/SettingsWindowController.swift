import AppKit

enum SettingsFormMetrics {
    static let horizontalInset: CGFloat = 16
    static let valueWidth: CGFloat = 210
}

private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SettingsSwitchHitArea: NSButton {
    private weak var toggle: SettingsSwitch?

    init(toggle: SettingsSwitch) {
        self.toggle = toggle
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        refusesFirstResponder = true
        setAccessibilityHidden(true)
        target = self
        action = #selector(toggleSetting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggleSetting() {
        guard let toggle, toggle.isEnabled else { return }
        toggle.window?.makeFirstResponder(toggle)
        toggle.activate()
    }
}

final class SettingsWindowController: NSWindowController {
    private var settingsViewController: SettingsViewController
    private let documentStore: DocumentStore?
    private weak var readerWindow: MainWindowController?
    var readerWindowID: UUID? { readerWindow?.windowID }

    init(
        configuration: AppConfiguration,
        documentStore: DocumentStore? = nil,
        onConfigurationChanged: @escaping (AppConfiguration) -> Void
    ) {
        self.documentStore = documentStore
        settingsViewController = SettingsViewController(configuration: configuration)
        settingsViewController.loadViewIfNeeded()
        let contentSize = NSSize(width: 900, height: 600)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = settingsViewController
        window.title = L10n.text("Settings", "设置")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 780, height: 550)
        window.setContentSize(contentSize)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()

        super.init(window: window)

        settingsViewController.onConfigurationChanged = onConfigurationChanged
        settingsViewController.tabPlacement.onSelect = { [weak self] mode in
            guard let self, let reader = self.readerWindow,
                  self.documentStore?.windowWorkspace(for: reader.windowID)?.isClosed == false else { return }
            reader.chooseTabPresentationMode(mode)
        }
        if let documentStore {
            NotificationCenter.default.addObserver(self, selector: #selector(tabContextChanged(_:)),
                                                   name: .documentStoreDidChange, object: documentStore)
        }
        refreshChromeColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func sync(configuration: AppConfiguration) {
        guard settingsViewController.language != configuration.language, let window else {
            settingsViewController.apply(configuration: configuration)
            return
        }
        // Rebuild the labels and menus without replacing the window or its reader binding.
        let frame = window.frame
        let page = settingsViewController.selectedPage
        let replacement = SettingsViewController(configuration: configuration)
        replacement.onConfigurationChanged = settingsViewController.onConfigurationChanged
        replacement.tabPlacement.onSelect = settingsViewController.tabPlacement.onSelect
        replacement.loadViewIfNeeded()
        settingsViewController = replacement
        window.contentViewController = replacement
        window.title = L10n.text("Settings", "设置")
        window.setFrame(frame, display: true)
        replacement.selectPage(page)
        refreshTabPlacement()
        refreshChromeColors()
    }

    func followReaderWindow(_ reader: MainWindowController?) {
        // Settings can become the key window while editing a particular reader.
        readerWindow = reader
        refreshTabPlacement()
    }

    @objc private func tabContextChanged(_ notification: Notification) {
        guard let readerWindowID, notification.affects(windowID: readerWindowID),
              !notification.documentStoreChange.intersection([.tabs, .sidebarVisibility, .appearance, .content]).isEmpty
        else { return }
        refreshTabPlacement()
    }

    private func refreshTabPlacement() {
        let workspace = readerWindowID.flatMap { documentStore?.windowWorkspace(for: $0) }
        settingsViewController.tabPlacement.update(
            mode: workspace?.isClosed == false ? workspace?.tabPresentationMode : nil
        )
    }

    func refreshChromeColors() {
        SettingsChrome.apply(to: settingsViewController.view)
    }

    func selectPage(_ page: SettingsPage) {
        settingsViewController.selectPage(page)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        refreshChromeColors()
    }
}

final class SettingsCategoryButton: NSButton {
    private var hoverTracking: NSTrackingArea?
    private(set) var isHovered = false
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

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if state == .on {
            ruleColor.setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: TabChrome.ruleThickness, height: bounds.height))
        }
    }
}

enum SettingsPage: Int, CaseIterable {
    case general, appearance, reading, layout, library, shortcuts

    var title: String {
        switch self {
        case .general: L10n.text("General", "通用")
        case .appearance: L10n.text("Appearance", "外观")
        case .reading: L10n.text("Reading", "阅读")
        case .layout: L10n.text("Layout", "布局")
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
        case .library: "folder"
        case .shortcuts: "keyboard"
        }
    }

    var sidebarIcon: NSImage {
        let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!
        // Give each symbol the same column and inset; their natural widths vary.
        let icon = NSImage(size: NSSize(width: 34, height: 20), flipped: false) { bounds in
            let size = symbol.size
            symbol.draw(at: NSPoint(x: 17 - size.width / 2, y: bounds.midY - size.height / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        icon.isTemplate = true
        return icon
    }
}

private final class SettingsViewController: NSViewController, NSSearchFieldDelegate {
    var onConfigurationChanged: ((AppConfiguration) -> Void)?
    let tabPlacement = SettingsTabPlacementView()

    private var configuration: AppConfiguration
    var language: AppLanguage { configuration.language }
    private(set) var selectedPage: SettingsPage = .general
    private var isApplyingConfiguration = false
    private var previewedThemes: ThemeSelection?

    private let sidebar = SidebarMaterialView()
    private let pageTitle = NSTextField(labelWithString: "")
    private var navigationButtons: [SettingsPage: NSButton] = [:]
    private var pages: [SettingsPage: NSView] = [:]
    private let libraryContainer = NSView()
    private let shortcutsContainer = NSView()
    private lazy var appearancePage = SettingsAppearanceView(
        mode: modePopUp, lightPreset: lightThemePopUp, darkPreset: darkThemePopUp,
        lightColors: makeBackgroundControls(isDark: false), darkColors: makeBackgroundControls(isDark: true)
    )
    private let libraryScrollView = NSScrollView()
    private let libraryContentView = FlippedContentView()
    private let libraryFoldersStackView = NSStackView()
    private let libraryHintLabel = NSTextField(
        wrappingLabelWithString: L10n.text("Library folders are scanned for PDFs when opening from the library.", "打开资料库时会扫描这些文件夹中的 PDF。")
    )
    private let libraryEmptyLabel = NSTextField(labelWithString: L10n.text("No library folders configured.", "尚未添加资料库文件夹。"))
    private let addLibraryFolderButton = SettingsListActionButton(label: L10n.text("Add Folder…", "添加文件夹…"))
    private let shortcutsScrollView = NSScrollView()
    private let shortcutsContentView = FlippedContentView()
    private let shortcutsStackView = NSStackView()
    private let shortcutsHintLabel = NSTextField(
        wrappingLabelWithString: L10n.text(
            "Click a shortcut to record. Esc cancels. Right-click to set it to Esc.",
            "点击快捷键开始录制，按 Esc 取消。右键可设为 Esc。"
        )
    )
    private let shortcutSearchField = SettingsChrome.SearchField(frame: .zero)
    private let resetAllShortcutsButton = SettingsListActionButton(label: L10n.text("Reset All", "全部重置"))
    private let shortcutsErrorLabel = NSTextField(wrappingLabelWithString: "")

    private let languagePopUp = SettingsPopUpButton()
    private let modePopUp = SettingsPopUpButton()
    private let lightThemePopUp = SettingsPopUpButton(valueAlignment: .left)
    private let darkThemePopUp = SettingsPopUpButton(valueAlignment: .left)
    private let lightPageBackground = NSColorWell()
    private let lightWindowBackground = NSColorWell()
    private let darkPageBackground = NSColorWell()
    private let darkWindowBackground = NSColorWell()
    private let resetLightBackground = NSButton()
    private let resetDarkBackground = NSButton()
    private let displayModePopUp = SettingsPopUpButton()
    private let readingFocusWidthPopUp = SettingsPopUpButton()
    private var readingFocusCustomWidthRow: NSView?
    private let readingFocusCustomWidthSlider = NSSlider(
        value: Double(ReadingFocusSettings.default.customWidthRatio),
        minValue: Double(ReadingFocusSettings.minimumCustomWidthRatio),
        maxValue: Double(ReadingFocusSettings.maximumCustomWidthRatio),
        target: nil,
        action: nil
    )
    private let readingFocusCustomWidthValueLabel = NSTextField(labelWithString: "72%")
    private let readingFocusHeightSlider = NSSlider(
        value: Double(ReadingFocusSettings.default.height),
        minValue: Double(ReadingFocusSettings.minimumHeight),
        maxValue: Double(ReadingFocusSettings.maximumHeight),
        target: nil,
        action: nil
    )
    private let readingFocusHeightValueLabel = NSTextField(labelWithString: "96 pt")
    private let fitWidthSwitch = SettingsSwitch(frame: .zero)
    private let showPageCounterSwitch = SettingsSwitch(frame: .zero)
    private let autoLockAfterFitTextWidthSwitch = SettingsSwitch(frame: .zero)
    private let autoSavePopUp = SettingsPopUpButton()
    private let scrollSpeedSlider = NSSlider(value: 1, minValue: 0.5, maxValue: 3, target: nil, action: nil)
    private let scrollSpeedValueLabel = NSTextField(labelWithString: "1.0×")
    private let seamlessPagesSwitch = SettingsSwitch(frame: .zero)
    private let paneStylePopUp = SettingsPopUpButton()
    private let glassSwitch = SettingsSwitch(frame: .zero)
    private let leftSidebarWidthField = SettingsChrome.NumberField(frame: .zero)
    private let leftSidebarWidthStepper = NSStepper()
    private let leftSidebarWidthError = NSTextField(labelWithString: "")
    private let rightSidebarWidthField = SettingsChrome.NumberField(frame: .zero)
    private let rightSidebarWidthStepper = NSStepper()
    private let rightSidebarWidthError = NSTextField(labelWithString: "")
    private weak var editedSidebarWidthField: NSTextField?
    private let floatingOutlineHeightSlider = NSSlider(
        value: Double(AppConfiguration.default.layout.floatingOutlineHeight),
        minValue: Double(AppConfiguration.Layout.minimumFloatingOutlineHeight),
        maxValue: Double(AppConfiguration.Layout.maximumFloatingOutlineHeight),
        target: nil,
        action: nil
    )
    private let floatingOutlineHeightValueLabel = NSTextField(labelWithString: "360 pt")
    private let autoCheckUpdatesSwitch = SettingsSwitch(frame: .zero)
    private let codexIntegrationSwitch = SettingsSwitch(frame: .zero)
    private var shortcutButtons: [ShortcutCommand: SettingsShortcutCaptureButton] = [:]
    private var shortcutDefaultLabels: [ShortcutCommand: NSTextField] = [:]
    private var shortcutDefaultViews: [ShortcutCommand: ShortcutSequenceView] = [:]
    private var shortcutClearButtons: [ShortcutCommand: NSButton] = [:]
    private var shortcutRestoreButtons: [ShortcutCommand: NSButton] = [:]

    init(configuration: AppConfiguration) {
        self.configuration = configuration
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Settings", "设置")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let contentView = NSView()

        contentView.identifier = .init("settingsRoot")
        sidebar.identifier = .init("settingsSidebar")
        let sidebarTitle = NSTextField(labelWithString: L10n.text("Settings", "设置"))
        sidebarTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        SettingsChrome.setTextStyle(.secondary, for: sidebarTitle)
        let navigation = NSStackView()
        navigation.orientation = .vertical
        navigation.alignment = .leading
        navigation.spacing = 3
        for page in SettingsPage.allCases {
            let button = SettingsCategoryButton(title: page.title, target: self, action: #selector(handlePageChanged(_:)))
            button.tag = page.rawValue
            button.identifier = .init("settingsNav.\(page)")
            button.image = page.sidebarIcon
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
            button.alignment = .left
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.font = .systemFont(ofSize: 14)
            button.setButtonType(.pushOnPushOff)
            button.setAccessibilityLabel(page.title)
            button.wantsLayer = true
            button.heightAnchor.constraint(equalToConstant: 38).isActive = true
            navigation.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
            navigationButtons[page] = button
        }
        pageTitle.font = .systemFont(ofSize: 24, weight: .semibold)
        pageTitle.identifier = .init("settingsPageTitle")

        let divider = NSView()
        divider.identifier = .init("settingsDivider")
        let detail = NSView()
        let body = NSView()
        for component in [sidebar, divider, detail] {
            component.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(component)
        }
        for component in [pageTitle, body] {
            component.translatesAutoresizingMaskIntoConstraints = false
            detail.addSubview(component)
        }
        for component in [sidebarTitle, navigation] {
            component.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(component)
        }
        // Keep the form readable even when the user expands the window to a large display.
        let availableWidth = body.widthAnchor.constraint(equalTo: detail.widthAnchor, constant: -56)
        availableWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            availableWidth,
            sidebar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: contentView.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 172),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: sidebar.topAnchor),
            divider.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            sidebarTitle.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 18),
            sidebarTitle.centerYAnchor.constraint(equalTo: pageTitle.centerYAnchor),
            navigation.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 8),
            navigation.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -8),
            navigation.topAnchor.constraint(equalTo: pageTitle.bottomAnchor, constant: 18),
            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            detail.topAnchor.constraint(equalTo: contentView.topAnchor),
            detail.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            pageTitle.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            pageTitle.topAnchor.constraint(equalTo: detail.topAnchor, constant: 32),
            body.centerXAnchor.constraint(equalTo: detail.centerXAnchor),
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 840),
            body.widthAnchor.constraint(lessThanOrEqualTo: detail.widthAnchor, constant: -56),
            body.topAnchor.constraint(equalTo: pageTitle.bottomAnchor, constant: 22),
            body.bottomAnchor.constraint(equalTo: detail.bottomAnchor, constant: -24),
        ])

        buildFormPages()
        buildLibraryPage()
        buildShortcutsPage()
        pages[.appearance] = formPage([appearancePage])
        pages[.library] = libraryContainer
        pages[.shortcuts] = shortcutsContainer
        for page in SettingsPage.allCases {
            let pane = pages[page]!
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

        view = contentView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        for language in AppLanguage.allCases {
            let title: String
            switch language {
            case .automatic: title = L10n.text("Automatic", "自动")
            case .english: title = "English"
            case .chinese: title = "中文"
            }
            languagePopUp.addItem(withTitle: title)
            languagePopUp.lastItem?.representedObject = language.rawValue
        }

        for style in AppConfiguration.PaneStyle.allCases {
            let title = style == .comfortable ? L10n.text("Comfortable", "舒适") : L10n.text("Compact", "紧凑")
            paneStylePopUp.addItem(withTitle: title)
            paneStylePopUp.lastItem?.representedObject = style.rawValue
        }

        for mode in ReaderDisplayMode.allCases {
            displayModePopUp.addItem(withTitle: mode.menuTitle)
            displayModePopUp.lastItem?.representedObject = mode.rawValue
        }

        for mode in ReadingFocusWidthMode.allCases {
            readingFocusWidthPopUp.addItem(withTitle: mode.menuTitle)
            readingFocusWidthPopUp.lastItem?.representedObject = mode.rawValue
        }

        for mode in AppearanceMode.allCases {
            modePopUp.addItem(withTitle: mode.menuTitle)
            modePopUp.lastItem?.representedObject = mode.rawValue
        }

        for theme in LightTheme.allCases {
            lightThemePopUp.addItem(withTitle: theme.menuTitle)
            lightThemePopUp.lastItem?.representedObject = theme.rawValue
        }

        for theme in DarkTheme.allCases {
            darkThemePopUp.addItem(withTitle: theme.menuTitle)
            darkThemePopUp.lastItem?.representedObject = theme.rawValue
        }

        for policy in AnnotationSavePolicy.allCases {
            autoSavePopUp.addItem(withTitle: policy.menuTitle)
            autoSavePopUp.lastItem?.representedObject = policy.rawValue
        }

        apply(configuration: configuration)
        selectPage(.general)
    }

    func apply(configuration: AppConfiguration) {
        let shortcutsChanged = self.configuration.shortcuts != configuration.shortcuts
        let libraryChanged = self.configuration.library != configuration.library || libraryFoldersStackView.arrangedSubviews.isEmpty
        self.configuration = configuration
        guard isViewLoaded else { return }

        isApplyingConfiguration = true
        defer { isApplyingConfiguration = false }

        selectItem(in: languagePopUp, matching: configuration.language.rawValue)
        selectItem(in: modePopUp, matching: configuration.appearance.mode.rawValue)
        selectItem(in: lightThemePopUp, matching: configuration.appearance.lightTheme.rawValue)
        selectItem(in: darkThemePopUp, matching: configuration.appearance.darkTheme.rawValue)
        applyBackgroundControls()
        selectItem(in: displayModePopUp, matching: configuration.reader.defaultDisplayMode.rawValue)
        fitWidthSwitch.state = configuration.reader.fitWidthOnOpen ? .on : .off
        autoLockAfterFitTextWidthSwitch.state = configuration.reader.autoLockAfterFitTextWidth ? .on : .off
        showPageCounterSwitch.state = configuration.reader.showPageCounter ? .on : .off
        seamlessPagesSwitch.state = configuration.reader.seamlessPages ? .on : .off
        scrollSpeedSlider.doubleValue = Double(configuration.reader.scrollSpeed)
        scrollSpeedValueLabel.stringValue = String(format: "%.1f×", scrollSpeedSlider.doubleValue)
        applyReadingFocusControls(configuration.reader.readingFocus)
        selectItem(in: autoSavePopUp, matching: configuration.annotations.autoSavePolicy.rawValue)
        selectItem(in: paneStylePopUp, matching: configuration.layout.paneStyle.rawValue)
        glassSwitch.state = configuration.layout.glassEnabled ? .on : .off
        tabPlacement.updatePreview(configuration.layout)
        applySidebarWidthControls(configuration.layout)
        applyFloatingOutlineHeightControls(configuration.layout)
        autoCheckUpdatesSwitch.state = configuration.updates.autoCheck ? .on : .off
        codexIntegrationSwitch.state = configuration.integrations.codexEnabled ? .on : .off
        setShortcutError("")
        resetAllShortcutsButton.isEnabled = configuration.shortcuts != .default
        if libraryChanged { rebuildLibraryFolderRows() }

        if shortcutsChanged, !shortcutsStackView.arrangedSubviews.isEmpty {
            if !shortcutSearchField.stringValue.isEmpty { rebuildShortcutRows() }
            applyShortcutRows(configuration)
        }
    }

    private func applyShortcutRows(_ configuration: AppConfiguration) {
        defer { SettingsChrome.apply(to: shortcutsStackView) }
        for command in ShortcutCommand.allCases {
            shortcutButtons[command]?.shortcut = configuration.shortcuts.bindings[command]
            if let defaultShortcut = AppConfiguration.default.shortcuts.bindings[command] {
                shortcutDefaultLabels[command]?.stringValue = L10n.text("Default", "默认")
                shortcutDefaultViews[command]?.configure(sequences: [KeyboardShortcutSequence([defaultShortcut])])
            } else if command.builtInShortcutSequence != nil {
                shortcutDefaultLabels[command]?.stringValue = L10n.text("Direct shortcut optional", "可选直接快捷键")
            } else {
                shortcutDefaultLabels[command]?.stringValue = L10n.text("No default shortcut", "无默认快捷键")
            }
            shortcutClearButtons[command]?.isEnabled = configuration.shortcuts.bindings[command] != nil
            shortcutRestoreButtons[command]?.isEnabled =
                configuration.shortcuts.bindings[command] != AppConfiguration.default.shortcuts.bindings[command]
        }
    }

    @objc
    private func handlePageChanged(_ sender: NSButton) {
        guard let page = SettingsPage(rawValue: sender.tag) else { return }
        selectPage(page)
    }

    func selectPage(_ page: SettingsPage) {
        selectedPage = page
        // The full command list contains hundreds of controls. Build it on first visit.
        if page == .shortcuts, shortcutsStackView.arrangedSubviews.isEmpty {
            rebuildShortcutRows()
            applyShortcutRows(configuration)
        }
        for (item, pane) in pages {
            if item != page, !pane.isHidden,
               let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: pane) {
                // Commit field edits before hiding their pane.
                view.window?.makeFirstResponder(navigationButtons[page])
            }
            pane.isHidden = item != page
            navigationButtons[item]?.state = item == page ? .on : .off
        }
        pageTitle.stringValue = page.title
        SettingsChrome.apply(to: sidebar)
    }

    @objc
    private func handleGeneralControlChanged(_ sender: Any?) {
        guard isApplyingConfiguration == false else { return }
        guard let languageRawValue = languagePopUp.selectedItem?.representedObject as? String,
              let language = AppLanguage(rawValue: languageRawValue),
              let modeRawValue = modePopUp.selectedItem?.representedObject as? String,
              let mode = AppearanceMode(rawValue: modeRawValue),
              let lightThemeRawValue = lightThemePopUp.selectedItem?.representedObject as? String,
              let lightTheme = LightTheme(rawValue: lightThemeRawValue),
              let darkThemeRawValue = darkThemePopUp.selectedItem?.representedObject as? String,
              let darkTheme = DarkTheme(rawValue: darkThemeRawValue),
              let styleValue = paneStylePopUp.selectedItem?.representedObject as? String,
              let paneStyle = AppConfiguration.PaneStyle(rawValue: styleValue),
              let displayModeRawValue = displayModePopUp.selectedItem?.representedObject as? String,
              let displayMode = ReaderDisplayMode(rawValue: displayModeRawValue),
              let focusWidthRawValue = readingFocusWidthPopUp.selectedItem?.representedObject as? String,
              let focusWidthMode = ReadingFocusWidthMode(rawValue: focusWidthRawValue),
              let autoSaveRawValue = autoSavePopUp.selectedItem?.representedObject as? String,
              let autoSavePolicy = AnnotationSavePolicy(rawValue: autoSaveRawValue) else {
            return
        }

        var updatedConfiguration = configuration
        updatedConfiguration.language = language
        updatedConfiguration.appearance.mode = mode
        updatedConfiguration.appearance.lightTheme = lightTheme
        updatedConfiguration.appearance.darkTheme = darkTheme
        updatedConfiguration.reader.defaultDisplayMode = displayMode
        updatedConfiguration.reader.fitWidthOnOpen = fitWidthSwitch.state == .on
        updatedConfiguration.reader.autoLockAfterFitTextWidth = autoLockAfterFitTextWidthSwitch.state == .on
        updatedConfiguration.reader.showPageCounter = showPageCounterSwitch.state == .on
        updatedConfiguration.reader.seamlessPages = seamlessPagesSwitch.state == .on
        updatedConfiguration.reader.scrollSpeed = CGFloat((scrollSpeedSlider.doubleValue * 10).rounded() / 10)
        scrollSpeedValueLabel.stringValue = String(format: "%.1f×", Double(updatedConfiguration.reader.scrollSpeed))
        updatedConfiguration.reader.readingFocus = ReadingFocusSettings(
            widthMode: focusWidthMode,
            customWidthRatio: normalizedReadingFocusCustomWidth(),
            height: normalizedReadingFocusHeight()
        )
        updatedConfiguration.annotations.autoSavePolicy = autoSavePolicy
        updatedConfiguration.layout.paneStyle = paneStyle
        updatedConfiguration.layout.glassEnabled = glassSwitch.state == .on
        updatedConfiguration.layout.floatingOutlineHeight = normalizedFloatingOutlineHeight(
            from: floatingOutlineHeightSlider
        )
        updatedConfiguration.updates.autoCheck = autoCheckUpdatesSwitch.state == .on
        updatedConfiguration.integrations.codexEnabled = codexIntegrationSwitch.state == .on
        publishConfigurationIfChanged(updatedConfiguration)
    }

    @objc
    private func handleSidebarWidthStepperChanged(_ sender: NSStepper) {
        guard isApplyingConfiguration == false else { return }
        let field: NSTextField
        switch sender {
        case leftSidebarWidthStepper:
            field = leftSidebarWidthField
        case rightSidebarWidthStepper:
            field = rightSidebarWidthField
        default:
            return
        }
        if field.currentEditor() != nil {
            editedSidebarWidthField = nil
            field.abortEditing()
        }
        setSidebarWidthError(false, for: field)
        commitSidebarWidth(CGFloat(sender.doubleValue), for: field)
    }

    @objc
    private func handleFloatingOutlineHeightSliderChanged(_ sender: NSSlider) {
        guard isApplyingConfiguration == false else { return }
        floatingOutlineHeightValueLabel.stringValue = floatingOutlineHeightDisplayString(
            normalizedFloatingOutlineHeight(from: sender)
        )
        handleGeneralControlChanged(sender)
    }

    @objc
    private func handleReadingFocusControlChanged(_ sender: Any?) {
        guard isApplyingConfiguration == false else { return }
        refreshReadingFocusLabelsAndAvailability()
        handleGeneralControlChanged(sender)
    }

    private func buildFormPages() {
        languagePopUp.translatesAutoresizingMaskIntoConstraints = false
        languagePopUp.identifier = NSUserInterfaceItemIdentifier("languagePopUp")
        languagePopUp.setAccessibilityLabel(L10n.text("Language", "语言"))
        languagePopUp.target = self
        languagePopUp.action = #selector(handleGeneralControlChanged(_:))

        modePopUp.translatesAutoresizingMaskIntoConstraints = false
        modePopUp.identifier = .init("appearanceModePopUp")
        modePopUp.target = self
        modePopUp.action = #selector(handleGeneralControlChanged(_:))

        lightThemePopUp.translatesAutoresizingMaskIntoConstraints = false
        lightThemePopUp.identifier = NSUserInterfaceItemIdentifier("lightThemePopUp")
        lightThemePopUp.target = self
        lightThemePopUp.action = #selector(handleGeneralControlChanged(_:))

        darkThemePopUp.translatesAutoresizingMaskIntoConstraints = false
        darkThemePopUp.identifier = NSUserInterfaceItemIdentifier("darkThemePopUp")
        darkThemePopUp.target = self
        darkThemePopUp.action = #selector(handleGeneralControlChanged(_:))

        paneStylePopUp.identifier = .init("paneStylePopUp")
        paneStylePopUp.target = self
        paneStylePopUp.action = #selector(handleGeneralControlChanged(_:))

        displayModePopUp.translatesAutoresizingMaskIntoConstraints = false
        displayModePopUp.identifier = NSUserInterfaceItemIdentifier("defaultDisplayModePopUp")
        displayModePopUp.target = self
        displayModePopUp.action = #selector(handleGeneralControlChanged(_:))

        readingFocusWidthPopUp.translatesAutoresizingMaskIntoConstraints = false
        readingFocusWidthPopUp.identifier = NSUserInterfaceItemIdentifier("readingFocusWidthPopUp")
        readingFocusWidthPopUp.setAccessibilityLabel(L10n.text("Reading focus width", "阅读聚焦宽度"))
        readingFocusWidthPopUp.target = self
        readingFocusWidthPopUp.action = #selector(handleReadingFocusControlChanged(_:))

        configureReadingFocusSlider(
            readingFocusCustomWidthSlider,
            identifier: "readingFocusCustomWidthSlider"
        )
        configureReadingFocusSlider(
            readingFocusHeightSlider,
            identifier: "readingFocusHeightSlider"
        )
        readingFocusCustomWidthValueLabel.identifier = NSUserInterfaceItemIdentifier(
            "readingFocusCustomWidthValueLabel"
        )
        readingFocusHeightValueLabel.identifier = NSUserInterfaceItemIdentifier(
            "readingFocusHeightValueLabel"
        )
        for label in [readingFocusCustomWidthValueLabel, readingFocusHeightValueLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            SettingsChrome.setTextStyle(.secondary, for: label)
            label.alignment = .right
        }

        scrollSpeedSlider.translatesAutoresizingMaskIntoConstraints = false
        scrollSpeedSlider.identifier = NSUserInterfaceItemIdentifier("scrollSpeedSlider")
        scrollSpeedSlider.isContinuous = true
        scrollSpeedSlider.target = self
        scrollSpeedSlider.action = #selector(handleGeneralControlChanged(_:))
        scrollSpeedSlider.toolTip = L10n.text("Base scrolling speed in continuous page layouts. Default: 1.0×.", "连续页面布局中的滚动速度，默认为 1.0×。")
        scrollSpeedValueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        scrollSpeedValueLabel.alignment = .right
        SettingsChrome.setTextStyle(.secondary, for: scrollSpeedValueLabel)
        scrollSpeedValueLabel.identifier = NSUserInterfaceItemIdentifier("scrollSpeedValueLabel")

        autoSavePopUp.translatesAutoresizingMaskIntoConstraints = false
        autoSavePopUp.identifier = .init("autoSavePopUp")
        autoSavePopUp.target = self
        autoSavePopUp.action = #selector(handleGeneralControlChanged(_:))

        configureSidebarWidthField(
            leftSidebarWidthField,
            identifier: "leftSidebarWidthField"
        )
        configureSidebarWidthField(
            rightSidebarWidthField,
            identifier: "rightSidebarWidthField"
        )
        configureSidebarWidthStepper(
            leftSidebarWidthStepper,
            minWidth: configuration.layout.leftSidebarMinWidth,
            maxWidth: configuration.layout.leftSidebarMaxWidth
        )
        configureSidebarWidthStepper(
            rightSidebarWidthStepper,
            minWidth: configuration.layout.rightSidebarMinWidth,
            maxWidth: configuration.layout.rightSidebarMaxWidth
        )

        floatingOutlineHeightSlider.translatesAutoresizingMaskIntoConstraints = false
        floatingOutlineHeightSlider.identifier = NSUserInterfaceItemIdentifier("floatingOutlineHeightSlider")
        floatingOutlineHeightSlider.isContinuous = true
        floatingOutlineHeightSlider.target = self
        floatingOutlineHeightSlider.action = #selector(handleFloatingOutlineHeightSliderChanged(_:))

        floatingOutlineHeightValueLabel.translatesAutoresizingMaskIntoConstraints = false
        floatingOutlineHeightValueLabel.identifier = NSUserInterfaceItemIdentifier(
            "floatingOutlineHeightValueLabel"
        )
        floatingOutlineHeightValueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        SettingsChrome.setTextStyle(.secondary, for: floatingOutlineHeightValueLabel)
        floatingOutlineHeightValueLabel.alignment = .right

        fitWidthSwitch.toolTip = L10n.text("Applies to newly opened PDFs.", "应用于新打开的 PDF。")
        readingFocusWidthPopUp.toolTip = L10n.text("Window adjustments made with ⌥F take precedence.", "使用 ⌥F 调整的窗口优先采用临时设置。")
        autoCheckUpdatesSwitch.toolTip = L10n.text(
            "For private repositories, set github_token under [updates] in config.toml.",
            "私有仓库需在 config.toml 的 [updates] 中设置 github_token。"
        )

        pages[.general] = formPage([
            formSection(L10n.text("Application", "应用"), rows: [
                formRow(L10n.text("Language", "语言"), languagePopUp),
                formSwitch(L10n.text("Check for updates on launch (GitHub Releases)", "启动时检查更新（GitHub Releases）"),
                           autoCheckUpdatesSwitch),
            ]),
            formSection(L10n.text("Annotations", "批注"), rows: [
                formRow(L10n.text("Auto-save", "自动保存"), autoSavePopUp),
            ]),
            formSection(L10n.text("Integrations", "集成"), rows: [
                formSwitch(L10n.text("Enable Codex integration", "启用 Codex 集成"),
                           codexIntegrationSwitch, identifier: "codexIntegrationCheckbox"),
            ]),
        ])
        let scrollSpeed = sliderControl(scrollSpeedSlider, valueLabel: scrollSpeedValueLabel)
        let focusCustomWidth = formRow(
            L10n.text("Custom width", "自定义宽度"),
            sliderControl(readingFocusCustomWidthSlider, valueLabel: readingFocusCustomWidthValueLabel)
        )
        readingFocusCustomWidthRow = focusCustomWidth
        let focusHeight = sliderControl(readingFocusHeightSlider, valueLabel: readingFocusHeightValueLabel)
        pages[.reading] = formPage([
            formSection(L10n.text("Pages", "页面"), rows: [
                formRow(L10n.text("Default display", "默认显示"), displayModePopUp),
                formSwitch(L10n.text("Fit width when opening a document", "打开文档时适应宽度"), fitWidthSwitch),
                formSwitch(L10n.text("Auto lock after fit text width", "适合文本宽度后自动锁定"),
                           autoLockAfterFitTextWidthSwitch, identifier: "autoLockAfterFitTextWidthCheckbox"),
                formSwitch(L10n.text("Remove gaps between pages", "移除页面间距"),
                           seamlessPagesSwitch, identifier: "seamlessPagesCheckbox"),
                formSwitch(L10n.text("Show page number at bottom right", "在右下角显示页码"),
                           showPageCounterSwitch, identifier: "showPageCounterCheckbox"),
                formRow(L10n.text("Scroll speed", "滚动速度"), scrollSpeed),
            ]),
            formSection(L10n.text("Reading focus", "阅读聚焦"), rows: [
                formRow(L10n.text("Width", "宽度"), readingFocusWidthPopUp),
                focusCustomWidth,
                formRow(L10n.text("Height", "高度"), focusHeight),
            ]),
        ])
        let placementTitle = NSTextField(labelWithString: L10n.text("Tabs in this window", "当前窗口的标签位置"))
        placementTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        placementTitle.identifier = .init("settingsSectionTitle")
        let placementSection = NSStackView(views: [placementTitle, tabPlacement])
        placementSection.orientation = .vertical
        placementSection.alignment = .leading
        placementSection.spacing = 12
        tabPlacement.widthAnchor.constraint(equalTo: placementSection.widthAnchor).isActive = true
        var panelRows = [formRow(L10n.text("Reading pane style", "阅读面板样式"), paneStylePopUp)]
        if #available(macOS 26.0, *) {
            panelRows.append(formSwitch(L10n.text("Liquid Glass", "玻璃效果"), glassSwitch, identifier: "glassSwitch"))
        }
        panelRows.append(sidebarWidthRow(L10n.text("Left width", "左侧宽度"), leftSidebarWidthField, leftSidebarWidthStepper))
        panelRows.append(sidebarWidthRow(L10n.text("Right width", "右侧宽度"), rightSidebarWidthField, rightSidebarWidthStepper))
        pages[.layout] = formPage([
            placementSection,
            formSection(L10n.text("Panels", "面板"), rows: panelRows),
            formSection(L10n.text("Floating outline", "浮动目录"), rows: [
                formRow(L10n.text("Maximum height", "最大高度"),
                        sliderControl(floatingOutlineHeightSlider, valueLabel: floatingOutlineHeightValueLabel)),
            ]),
        ])
    }

    private func makeBackgroundControls(isDark: Bool) -> NSStackView {
        let prefix = isDark ? "dark" : "light"
        let page = isDark ? darkPageBackground : lightPageBackground
        let window = isDark ? darkWindowBackground : lightWindowBackground
        let reset = isDark ? resetDarkBackground : resetLightBackground
        for (well, name, label) in [
            (page, "Page", L10n.text("PDF page", "PDF 页面")),
            (window, "Window", L10n.text("Window and sidebars", "窗口与侧栏")),
        ] {
            well.identifier = NSUserInterfaceItemIdentifier("\(prefix)\(name)Background")
            well.colorWellStyle = .minimal
            well.supportsAlpha = false
            well.target = self
            well.action = #selector(handleBackgroundChanged(_:))
            well.setAccessibilityLabel(L10n.text(
                "\(isDark ? "Dark" : "Light") \(label) background",
                "\(isDark ? "深色" : "浅色")\(label)背景"
            ))
            well.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                well.widthAnchor.constraint(equalToConstant: 34),
                well.heightAnchor.constraint(equalToConstant: 24),
            ])
        }
        reset.identifier = NSUserInterfaceItemIdentifier(isDark ? "resetDarkBackground" : "resetLightBackground")
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: L10n.text("Reset backgrounds", "重置背景"))
        reset.isBordered = false
        reset.target = self
        reset.action = #selector(handleResetBackground(_:))
        reset.toolTip = L10n.text("Use the theme’s page and window backgrounds", "使用主题默认的页面与窗口背景")
        NSLayoutConstraint.activate([
            reset.widthAnchor.constraint(equalToConstant: 28),
            reset.heightAnchor.constraint(equalToConstant: 28),
        ])

        func colorField(_ title: String, well: NSColorWell) -> NSView {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 13)
            SettingsChrome.setTextStyle(.secondary, for: label)
            let row = NSView()
            label.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(label)
            row.addSubview(well)
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(equalToConstant: 28),
                label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: well.leadingAnchor, constant: -5),
                well.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                well.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            ])
            return row
        }
        let pageField = colorField(L10n.text("Page", "页面"), well: page)
        let windowField = colorField(L10n.text("Window", "窗口"), well: window)
        let stack = NSStackView(views: [pageField, windowField, reset])
        pageField.widthAnchor.constraint(equalTo: windowField.widthAnchor).isActive = true
        stack.spacing = 12
        stack.alignment = .centerY
        return stack
    }

    private func applyBackgroundControls() {
        let appearance = configuration.appearance
        let selection = ThemeSelection(
            light: appearance.lightTheme, dark: appearance.darkTheme,
            lightBackground: appearance.lightBackground, darkBackground: appearance.darkBackground
        )
        guard previewedThemes != selection else { return }
        previewedThemes = selection
        let snapshot = ThemeRegistry.snapshot(for: selection)
        appearancePage.update(snapshot: snapshot)
        for (descriptor, name, page, window) in [
            (snapshot.light, NSAppearance.Name.aqua, lightPageBackground, lightWindowBackground),
            (snapshot.dark, NSAppearance.Name.darkAqua, darkPageBackground, darkWindowBackground),
        ] {
            let resolved = NSAppearance(named: name)!
            page.color = descriptor.color(for: .pageBackground, appearance: resolved)
            window.color = descriptor.color(for: .readerBackdrop, appearance: resolved)
            page.toolTip = L10n.text("PDF page", "PDF 页面") + " · \(ThemeHexColor(color: page.color)!.hexString)"
            window.toolTip = L10n.text("Window and sidebars", "窗口与侧栏") + " · \(ThemeHexColor(color: window.color)!.hexString)"
        }
        resetLightBackground.isEnabled = appearance.lightBackground != ThemeBackgroundOverrides()
        resetDarkBackground.isEnabled = appearance.darkBackground != ThemeBackgroundOverrides()
    }

    @objc private func handleBackgroundChanged(_ sender: NSColorWell) {
        guard !isApplyingConfiguration, let color = ThemeHexColor(color: sender.color) else { return }
        var updated = configuration
        switch sender {
        case lightPageBackground: updated.appearance.lightBackground.page = color
        case lightWindowBackground: updated.appearance.lightBackground.window = color
        case darkPageBackground: updated.appearance.darkBackground.page = color
        case darkWindowBackground: updated.appearance.darkBackground.window = color
        default: return
        }
        // The color well has already changed. A failed save must restore its previous color.
        previewedThemes = nil
        publishConfigurationIfChanged(updated)
    }

    @objc private func handleResetBackground(_ sender: NSButton) {
        var updated = configuration
        if sender === resetLightBackground {
            updated.appearance.lightBackground = .init()
        } else if sender === resetDarkBackground {
            updated.appearance.darkBackground = .init()
        }
        publishConfigurationIfChanged(updated)
    }

    private static let formValueInset: CGFloat = 8

    private func formRow(_ title: String, _ control: NSView, detail: NSTextField? = nil) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let labelArea: NSView
        if let detail {
            let labels = NSStackView(views: [label, detail])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            labelArea = labels
        } else {
            labelArea = label
        }
        labelArea.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(labelArea)
        row.addSubview(control)

        let isSwitch = control is SettingsSwitch
        if isSwitch { label.setAccessibilityHidden(true) }
        if let selector = control as? SettingsPopUpButton, selector.accessibilityLabel() == nil {
            selector.setAccessibilityLabel(title)
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            labelArea.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            labelArea.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor,
                                                 constant: -SettingsFormMetrics.horizontalInset),
            labelArea.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labelArea.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 5),
            labelArea.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -5),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor,
                                               constant: -SettingsFormMetrics.horizontalInset - (isSwitch ? Self.formValueInset : 0)),
        ])
        if !isSwitch && !(control is SettingsPopUpButton) {
            control.widthAnchor.constraint(equalToConstant: SettingsFormMetrics.valueWidth).isActive = true
        }
        return row
    }

    private func formSwitch(_ title: String, _ toggle: SettingsSwitch, identifier: String? = nil) -> NSView {
        toggle.identifier = identifier.map { NSUserInterfaceItemIdentifier($0) }
        toggle.target = self
        toggle.action = #selector(handleGeneralControlChanged(_:))
        toggle.setAccessibilityLabel(title)
        let row = formRow(title, toggle)
        let hitArea = SettingsSwitchHitArea(toggle: toggle)
        hitArea.toolTip = toggle.toolTip
        // The transparent button tracks mouse presses anywhere in the row; the switch keeps keyboard and AX focus.
        row.addSubview(hitArea, positioned: .above, relativeTo: toggle)
        NSLayoutConstraint.activate([
            hitArea.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            hitArea.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            hitArea.topAnchor.constraint(equalTo: row.topAnchor),
            hitArea.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
        return row
    }

    private func formSection(_ title: String, rows: [NSView]) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.identifier = .init("settingsSectionTitle")
        let surface = NSStackView(views: rows)
        surface.identifier = .init("settingsGroupSurface")
        surface.orientation = .vertical
        surface.alignment = .leading
        surface.distribution = .fill
        surface.spacing = 0
        for (index, row) in rows.enumerated() {
            row.widthAnchor.constraint(equalTo: surface.widthAnchor).isActive = true
            guard index > 0 else { continue }
            // Hiding a conditional row also hides its separator.
            let divider = NSView()
            divider.identifier = .init("settingsRowDivider")
            divider.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(divider, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
                divider.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -SettingsFormMetrics.horizontalInset),
                divider.topAnchor.constraint(equalTo: row.topAnchor),
                divider.heightAnchor.constraint(equalToConstant: 0.5),
            ])
        }
        let section = NSStackView(views: [label, surface])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 10
        surface.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func formPage(_ sections: [NSView]) -> NSView {
        let scrollView = NSScrollView()
        let document = FlippedContentView()
        configureVerticalScrollView(scrollView, document: document)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        for section in sections {
            stack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            // The document follows the form's natural height so controls stay readable when the window shrinks.
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
        ])
        return scrollView
    }

    private func configureVerticalScrollView(_ scrollView: NSScrollView, document: FlippedContentView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
        ])
    }

    private func pageDivider() -> NSView {
        let divider = NSView()
        divider.identifier = .init("settingsDivider")
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return divider
    }

    private func configureSidebarWidthField(_ field: NSTextField, identifier: String) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        field.alignment = .right
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
        field.delegate = self
    }

    private func configureSidebarWidthStepper(_ stepper: NSStepper, minWidth: CGFloat, maxWidth: CGFloat) {
        stepper.translatesAutoresizingMaskIntoConstraints = false
        stepper.minValue = Double(minWidth)
        stepper.maxValue = Double(maxWidth)
        stepper.increment = 10
        stepper.target = self
        stepper.action = #selector(handleSidebarWidthStepperChanged(_:))
    }

    private func sidebarWidthRow(_ title: String, _ field: NSTextField, _ stepper: NSStepper) -> NSView {
        let suffix = NSTextField(labelWithString: "pt")
        suffix.font = .systemFont(ofSize: 13)
        SettingsChrome.setTextStyle(.secondary, for: suffix)
        suffix.translatesAutoresizingMaskIntoConstraints = false

        let isLeft = field === leftSidebarWidthField
        field.setAccessibilityLabel(title)
        stepper.setAccessibilityLabel(title)
        stepper.identifier = .init(isLeft ? "leftSidebarWidthStepper" : "rightSidebarWidthStepper")
        let error = isLeft ? leftSidebarWidthError : rightSidebarWidthError
        error.identifier = .init(isLeft ? "leftSidebarWidthError" : "rightSidebarWidthError")
        error.font = .systemFont(ofSize: 12)
        error.isHidden = true
        SettingsChrome.setTextStyle(.error, for: error)

        let controls = NSStackView(views: [field, stepper, suffix])
        controls.alignment = .centerY
        controls.spacing = 6
        controls.translatesAutoresizingMaskIntoConstraints = false
        let trailingControl = NSView()
        trailingControl.addSubview(controls)
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: 68),
            field.heightAnchor.constraint(equalToConstant: 26),
            controls.trailingAnchor.constraint(equalTo: trailingControl.trailingAnchor, constant: -Self.formValueInset),
            controls.topAnchor.constraint(equalTo: trailingControl.topAnchor),
            controls.bottomAnchor.constraint(equalTo: trailingControl.bottomAnchor),
        ])

        return formRow(title, trailingControl, detail: error)
    }

    private func configureReadingFocusSlider(_ slider: NSSlider, identifier: String) {
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.identifier = NSUserInterfaceItemIdentifier(identifier)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(handleReadingFocusControlChanged(_:))
    }

    private func sliderControl(
        _ slider: NSSlider,
        valueLabel: NSTextField
    ) -> NSStackView {
        let stack = NSStackView(views: [slider, valueLabel])
        stack.distribution = .fill
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: Self.formValueInset)
        valueLabel.widthAnchor.constraint(equalToConstant: 49).isActive = true
        return stack
    }

    private func applySidebarWidthControls(_ layout: AppConfiguration.Layout) {
        // Theme changes sync the configuration while the user may still be typing a width.
        if leftSidebarWidthField.currentEditor() == nil {
            leftSidebarWidthField.integerValue = Int(layout.leftSidebarWidth.rounded())
        }
        leftSidebarWidthStepper.minValue = Double(layout.leftSidebarMinWidth)
        leftSidebarWidthStepper.maxValue = Double(layout.leftSidebarMaxWidth)
        leftSidebarWidthStepper.doubleValue = Double(layout.leftSidebarWidth)

        if rightSidebarWidthField.currentEditor() == nil {
            rightSidebarWidthField.integerValue = Int(layout.rightSidebarWidth.rounded())
        }
        rightSidebarWidthStepper.minValue = Double(layout.rightSidebarMinWidth)
        rightSidebarWidthStepper.maxValue = Double(layout.rightSidebarMaxWidth)
        rightSidebarWidthStepper.doubleValue = Double(layout.rightSidebarWidth)
    }

    private func applyFloatingOutlineHeightControls(_ layout: AppConfiguration.Layout) {
        floatingOutlineHeightSlider.doubleValue = Double(layout.floatingOutlineHeight)
        floatingOutlineHeightValueLabel.stringValue = floatingOutlineHeightDisplayString(
            layout.floatingOutlineHeight
        )
    }

    private func applyReadingFocusControls(_ settings: ReadingFocusSettings) {
        selectItem(in: readingFocusWidthPopUp, matching: settings.widthMode.rawValue)
        readingFocusCustomWidthSlider.doubleValue = Double(settings.customWidthRatio)
        readingFocusHeightSlider.doubleValue = Double(settings.height)
        refreshReadingFocusLabelsAndAvailability()
    }

    private func commitSidebarWidth(_ value: CGFloat, for field: NSTextField) {
        var updated = configuration
        if field === leftSidebarWidthField {
            updated.layout.leftSidebarWidth = min(
                max(value.rounded(), updated.layout.leftSidebarMinWidth), updated.layout.leftSidebarMaxWidth
            )
        } else {
            updated.layout.rightSidebarWidth = min(
                max(value.rounded(), updated.layout.rightSidebarMinWidth), updated.layout.rightSidebarMaxWidth
            )
        }
        if updated != configuration {
            publishConfigurationIfChanged(updated)
        }
        // AppKit still has the editor attached during its end-editing notification.
        restoreSidebarWidth(for: field)
    }

    private func restoreSidebarWidth(for field: NSTextField) {
        let layout = configuration.layout
        let width = field === leftSidebarWidthField ? layout.leftSidebarWidth : layout.rightSidebarWidth
        field.integerValue = Int(width.rounded())
    }

    private func setSidebarWidthError(_ isVisible: Bool, for field: NSTextField) {
        let error = field === leftSidebarWidthField ? leftSidebarWidthError : rightSidebarWidthError
        guard error.isHidden == isVisible else { return }
        let stepper = field === leftSidebarWidthField ? leftSidebarWidthStepper : rightSidebarWidthStepper
        let range = "\(Int(stepper.minValue))–\(Int(stepper.maxValue))"
        let message = L10n.text("Enter a width of \(range) pt.", "请输入 \(range) pt 范围内的数字。")
        error.stringValue = isVisible ? message : ""
        error.isHidden = !isVisible
        field.setAccessibilityHelp(isVisible ? message : nil)
        if isVisible {
            SettingsChrome.apply(to: error)
            let announcement = [field.accessibilityLabel(), message].compactMap { $0 }.joined(separator: " ")
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: announcement,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    private func normalizedFloatingOutlineHeight(from slider: NSSlider) -> CGFloat {
        min(
            max(
                CGFloat(slider.doubleValue.rounded()),
                AppConfiguration.Layout.minimumFloatingOutlineHeight
            ),
            AppConfiguration.Layout.maximumFloatingOutlineHeight
        )
    }

    private func floatingOutlineHeightDisplayString(_ value: CGFloat) -> String {
        "\(Int(value.rounded())) pt"
    }

    private func normalizedReadingFocusCustomWidth() -> CGFloat {
        min(
            max(
                CGFloat(readingFocusCustomWidthSlider.doubleValue),
                ReadingFocusSettings.minimumCustomWidthRatio
            ),
            ReadingFocusSettings.maximumCustomWidthRatio
        )
    }

    private func normalizedReadingFocusHeight() -> CGFloat {
        min(
            max(
                CGFloat(readingFocusHeightSlider.doubleValue.rounded()),
                ReadingFocusSettings.minimumHeight
            ),
            ReadingFocusSettings.maximumHeight
        )
    }

    private func refreshReadingFocusLabelsAndAvailability() {
        let widthMode = (readingFocusWidthPopUp.selectedItem?.representedObject as? String)
            .flatMap(ReadingFocusWidthMode.init(rawValue:))
            ?? .page
        let usesCustomWidth = widthMode == .custom
        readingFocusCustomWidthSlider.isEnabled = usesCustomWidth
        if let row = readingFocusCustomWidthRow, row.isHidden == usesCustomWidth {
            row.isHidden = !usesCustomWidth
            if usesCustomWidth { SettingsChrome.apply(to: row) }
        }
        readingFocusCustomWidthValueLabel.stringValue =
            "\(Int((normalizedReadingFocusCustomWidth() * 100).rounded()))%"
        readingFocusHeightValueLabel.stringValue =
            "\(Int(normalizedReadingFocusHeight().rounded())) pt"
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard isApplyingConfiguration == false,
              let field = obj.object as? NSTextField,
              field === leftSidebarWidthField || field === rightSidebarWidthField else { return }
        guard editedSidebarWidthField === field else {
            restoreSidebarWidth(for: field)
            return
        }
        editedSidebarWidthField = nil
        let input = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let width = Double(input), width.isFinite else {
            restoreSidebarWidth(for: field)
            setSidebarWidthError(true, for: field)
            return
        }
        commitSidebarWidth(CGFloat(width), for: field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)),
              let field = control as? NSTextField,
              field === leftSidebarWidthField || field === rightSidebarWidthField else { return false }
        editedSidebarWidthField = nil
        field.abortEditing()
        restoreSidebarWidth(for: field)
        setSidebarWidthError(false, for: field)
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === shortcutSearchField {
            rebuildShortcutRows()
            applyShortcutRows(configuration)
        } else if field === leftSidebarWidthField || field === rightSidebarWidthField {
            editedSidebarWidthField = field
            setSidebarWidthError(false, for: field)
        }
    }

    private func buildLibraryPage() {
        libraryHintLabel.translatesAutoresizingMaskIntoConstraints = false
        libraryHintLabel.font = .systemFont(ofSize: 13)
        SettingsChrome.setTextStyle(.secondary, for: libraryHintLabel)
        libraryHintLabel.maximumNumberOfLines = 0
        libraryHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addLibraryFolderButton.translatesAutoresizingMaskIntoConstraints = false
        addLibraryFolderButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addLibraryFolderButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        addLibraryFolderButton.imagePosition = .imageLeading
        addLibraryFolderButton.imageHugsTitle = true
        addLibraryFolderButton.target = self
        addLibraryFolderButton.action = #selector(addLibraryFolder(_:))
        addLibraryFolderButton.widthAnchor.constraint(equalToConstant: SettingsListActionButton.textWidth).isActive = true

        libraryEmptyLabel.font = .systemFont(ofSize: 13)
        SettingsChrome.setTextStyle(.secondary, for: libraryEmptyLabel)

        libraryFoldersStackView.orientation = .vertical
        libraryFoldersStackView.alignment = .leading
        libraryFoldersStackView.spacing = 0
        libraryFoldersStackView.translatesAutoresizingMaskIntoConstraints = false
        libraryContentView.addSubview(libraryFoldersStackView)

        let header = NSStackView(views: [libraryHintLabel, addLibraryFolderButton])
        header.alignment = .centerY
        header.spacing = 20
        header.translatesAutoresizingMaskIntoConstraints = false
        let divider = pageDivider()
        for component in [header, divider, libraryScrollView] {
            libraryContainer.addSubview(component)
        }
        configureVerticalScrollView(libraryScrollView, document: libraryContentView)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: libraryContainer.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: libraryContainer.trailingAnchor, constant: -4),
            header.topAnchor.constraint(equalTo: libraryContainer.topAnchor),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: libraryContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: libraryContainer.trailingAnchor),

            libraryScrollView.leadingAnchor.constraint(equalTo: libraryContainer.leadingAnchor),
            libraryScrollView.trailingAnchor.constraint(equalTo: libraryContainer.trailingAnchor),
            libraryScrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            libraryScrollView.bottomAnchor.constraint(equalTo: libraryContainer.bottomAnchor),

            libraryFoldersStackView.leadingAnchor.constraint(equalTo: libraryContentView.leadingAnchor),
            libraryFoldersStackView.trailingAnchor.constraint(equalTo: libraryContentView.trailingAnchor, constant: -4),
            libraryFoldersStackView.topAnchor.constraint(equalTo: libraryContentView.topAnchor, constant: 10),
            libraryFoldersStackView.bottomAnchor.constraint(equalTo: libraryContentView.bottomAnchor, constant: -12),
        ])
    }

    private func buildShortcutsPage() {
        shortcutsHintLabel.identifier = .init("shortcutsHintLabel")
        shortcutsHintLabel.font = .systemFont(ofSize: 12)
        SettingsChrome.setTextStyle(.secondary, for: shortcutsHintLabel)
        shortcutsHintLabel.maximumNumberOfLines = 0
        shortcutsHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        shortcutSearchField.translatesAutoresizingMaskIntoConstraints = false
        shortcutSearchField.identifier = NSUserInterfaceItemIdentifier("shortcutSearchField")
        shortcutSearchField.placeholderString = L10n.text("Filter actions", "搜索操作")
        shortcutSearchField.font = .systemFont(ofSize: 14)
        shortcutSearchField.delegate = self

        resetAllShortcutsButton.target = self
        resetAllShortcutsButton.action = #selector(resetAllShortcuts(_:))

        shortcutsErrorLabel.identifier = NSUserInterfaceItemIdentifier("shortcutsErrorLabel")
        shortcutsErrorLabel.font = .systemFont(ofSize: 12, weight: .medium)
        SettingsChrome.setTextStyle(.error, for: shortcutsErrorLabel)
        shortcutsErrorLabel.maximumNumberOfLines = 0
        shortcutsErrorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let messages = NSStackView(views: [shortcutsHintLabel, shortcutsErrorLabel])
        messages.orientation = .vertical
        messages.alignment = .leading
        messages.spacing = 5
        messages.detachesHiddenViews = true
        setShortcutError("")

        shortcutsStackView.orientation = .vertical
        shortcutsStackView.alignment = .leading
        shortcutsStackView.spacing = 0
        shortcutsStackView.translatesAutoresizingMaskIntoConstraints = false

        shortcutsContentView.addSubview(shortcutsStackView)
        let divider = pageDivider()
        for control in [shortcutSearchField, resetAllShortcutsButton, messages, divider, shortcutsScrollView] {
            control.translatesAutoresizingMaskIntoConstraints = false
            shortcutsContainer.addSubview(control)
        }
        shortcutsScrollView.identifier = .init("shortcutsScrollView")
        configureVerticalScrollView(shortcutsScrollView, document: shortcutsContentView)
        NSLayoutConstraint.activate([
            shortcutSearchField.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            shortcutSearchField.topAnchor.constraint(equalTo: shortcutsContainer.topAnchor),
            shortcutSearchField.trailingAnchor.constraint(equalTo: resetAllShortcutsButton.leadingAnchor,
                                                          constant: -SettingsFormMetrics.horizontalInset),
            shortcutSearchField.heightAnchor.constraint(equalToConstant: 30),
            resetAllShortcutsButton.widthAnchor.constraint(equalToConstant: SettingsListActionButton.textWidth),
            resetAllShortcutsButton.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor, constant: -4),
            resetAllShortcutsButton.centerYAnchor.constraint(equalTo: shortcutSearchField.centerYAnchor),
            messages.topAnchor.constraint(equalTo: shortcutSearchField.bottomAnchor, constant: 9),
            messages.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            messages.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor),
            divider.topAnchor.constraint(equalTo: messages.bottomAnchor, constant: 11),
            divider.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor),
            shortcutsScrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            shortcutsScrollView.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            shortcutsScrollView.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor),
            shortcutsScrollView.bottomAnchor.constraint(equalTo: shortcutsContainer.bottomAnchor),
            shortcutsStackView.leadingAnchor.constraint(equalTo: shortcutsContentView.leadingAnchor),
            shortcutsStackView.trailingAnchor.constraint(equalTo: shortcutsContentView.trailingAnchor, constant: -4),
            shortcutsStackView.topAnchor.constraint(equalTo: shortcutsContentView.topAnchor, constant: 10),
            shortcutsStackView.bottomAnchor.constraint(equalTo: shortcutsContentView.bottomAnchor, constant: -12),
        ])
    }

    private func rebuildShortcutRows() {
        shortcutsStackView.arrangedSubviews.forEach { view in
            shortcutsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        shortcutButtons.removeAll(keepingCapacity: true)
        shortcutDefaultLabels.removeAll(keepingCapacity: true)
        shortcutDefaultViews.removeAll(keepingCapacity: true)
        shortcutClearButtons.removeAll(keepingCapacity: true)
        shortcutRestoreButtons.removeAll(keepingCapacity: true)

        let matchingCommands = ShortcutCommand.allCases.filter {
            $0.matchesShortcutSearch(
                shortcutSearchField.stringValue,
                binding: configuration.shortcuts.bindings[$0]
            )
        }
        if matchingCommands.isEmpty {
            let empty = NSTextField(labelWithString: L10n.text("No matching actions", "没有匹配的操作"))
            empty.font = .systemFont(ofSize: 14)
            SettingsChrome.setTextStyle(.secondary, for: empty)
            shortcutsStackView.addArrangedSubview(empty)
            return
        }
        for section in ShortcutSection.allCases {
            let sectionCommands = matchingCommands.filter { $0.shortcutSection == section }
            guard sectionCommands.isEmpty == false else { continue }
            if let precedingRow = shortcutsStackView.arrangedSubviews.last {
                shortcutsStackView.setCustomSpacing(8, after: precedingRow)
            }
            let header = makeShortcutSectionHeader(section.title)
            shortcutsStackView.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: shortcutsStackView.widthAnchor).isActive = true
            for command in sectionCommands {
                let row = makeShortcutRow(for: command)
                shortcutsStackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: shortcutsStackView.widthAnchor).isActive = true
            }
        }
    }

    private func makeShortcutSectionHeader(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        SettingsChrome.setTextStyle(.secondary, for: label)
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5),
            container.heightAnchor.constraint(equalToConstant: 29),
        ])
        return container
    }

    private func rebuildLibraryFolderRows() {
        defer { SettingsChrome.apply(to: libraryFoldersStackView) }
        libraryFoldersStackView.arrangedSubviews.forEach { view in
            libraryFoldersStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        guard configuration.library.folderURLs.isEmpty == false else {
            libraryFoldersStackView.addArrangedSubview(libraryEmptyLabel)
            return
        }

        for folderURL in configuration.library.folderURLs {
            let row = makeLibraryFolderRow(for: folderURL)
            libraryFoldersStackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: libraryFoldersStackView.widthAnchor).isActive = true
        }
    }

    private func makeLibraryFolderRow(for folderURL: URL) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: FileManager.default.displayName(atPath: folderURL.path))
        name.font = .systemFont(ofSize: 14, weight: .medium)
        let path = NSTextField(labelWithString: (folderURL.path as NSString).abbreviatingWithTildeInPath)
        path.font = .systemFont(ofSize: 12)
        SettingsChrome.setTextStyle(.secondary, for: path)
        let labels = NSStackView(views: [name, path])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [name, path] {
            // Truncate the folder text before AppKit widens the settings window.
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingMiddle
            label.cell?.wraps = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        labels.spacing = 2
        labels.clipsToBounds = true
        labels.toolTip = folderURL.path
        labels.translatesAutoresizingMaskIntoConstraints = false
        let folderSymbol = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))!
        let icon = NSImageView(image: folderSymbol)
        icon.setAccessibilityHidden(true)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let removeButton = SettingsListActionButton(
            label: L10n.text("Remove", "移除"), target: self, action: #selector(removeLibraryFolder(_:))
        )
        removeButton.identifier = NSUserInterfaceItemIdentifier(folderURL.path)
        removeButton.setAccessibilityLabel(L10n.text("Remove \(name.stringValue) from Library", "从资料库移除\(name.stringValue)"))
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        let divider = pageDivider()
        divider.identifier = .init("settingsRowDivider")
        for component in [icon, labels, removeButton, divider] {
            row.addSubview(component)
        }

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -18),

            removeButton.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            removeButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: SettingsListActionButton.textWidth),

            divider.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            row.heightAnchor.constraint(equalToConstant: 54),
        ])

        return row
    }

    @objc
    private func addLibraryFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.message = L10n.text("Choose folders whose PDFs should appear in the library.", "选择需要在资料库中显示 PDF 的文件夹。")

        guard panel.runModal() == .OK else { return }

        var folderURLs = configuration.library.folderURLs
        var seenPaths = Set(folderURLs.map { $0.standardizedFileURL.path })
        for url in panel.urls.map(\.standardizedFileURL) {
            guard seenPaths.insert(url.path).inserted else { continue }
            folderURLs.append(url)
        }
        updateLibraryFolderURLs(folderURLs)
    }

    @objc
    private func removeLibraryFolder(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        updateLibraryFolderURLs(
            configuration.library.folderURLs.filter { $0.standardizedFileURL.path != path }
        )
    }

    private func updateLibraryFolderURLs(_ folderURLs: [URL]) {
        var updatedConfiguration = configuration
        updatedConfiguration.library.folderURLs = folderURLs
        publishConfigurationIfChanged(updatedConfiguration)
    }

    private func makeShortcutRow(for command: ShortcutCommand) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.identifier = NSUserInterfaceItemIdentifier("shortcutRow.\(command.rawValue)")

        let titleLabel = NSTextField(labelWithString: command.menuTitle)
        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.toolTip = command.menuTitle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let captureButton = SettingsShortcutCaptureButton(frame: .zero)
        captureButton.translatesAutoresizingMaskIntoConstraints = false
        captureButton.identifier = NSUserInterfaceItemIdentifier("shortcutCapture.\(command.rawValue)")
        captureButton.setAccessibilityLabel(L10n.text("Edit shortcut for \(command.menuTitle)", "编辑\(command.menuTitle)的快捷键"))
        captureButton.onShortcutCaptured = { [weak self] shortcut in
            self?.updateShortcut(shortcut, for: command)
        }

        let defaultLabel = NSTextField(labelWithString: "")
        defaultLabel.font = .systemFont(ofSize: 11.5)
        SettingsChrome.setTextStyle(.tertiary, for: defaultLabel)
        defaultLabel.lineBreakMode = .byTruncatingTail
        defaultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        defaultLabel.translatesAutoresizingMaskIntoConstraints = false

        let defaultView = ShortcutSequenceView()
        defaultView.identifier = NSUserInterfaceItemIdentifier("shortcutDefault.\(command.rawValue)")
        defaultView.configure(sequences: [])

        let metadataViews: [NSView]
        if let builtInSequence = command.builtInShortcutSequence {
            let builtInLabel = NSTextField(labelWithString: L10n.text("Built-in", "内置"))
            builtInLabel.font = .systemFont(ofSize: 11.5)
            SettingsChrome.setTextStyle(.tertiary, for: builtInLabel)
            let builtInView = ShortcutSequenceView()
            builtInView.identifier = NSUserInterfaceItemIdentifier("shortcutBuiltIn.\(command.rawValue)")
            builtInView.configure(sequences: [builtInSequence])
            metadataViews = [defaultLabel, defaultView, builtInLabel, builtInView]
        } else {
            metadataViews = [defaultLabel, defaultView]
        }
        let metadataStack = NSStackView(views: metadataViews)
        metadataStack.orientation = .horizontal
        metadataStack.alignment = .centerY
        metadataStack.spacing = 6
        metadataStack.translatesAutoresizingMaskIntoConstraints = false
        metadataStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let clearButton = SettingsListActionButton(
            icon: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil),
            target: self,
            action: #selector(clearShortcut(_:))
        )
        clearButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        clearButton.toolTip = L10n.text("Clear Shortcut", "清除快捷键")
        clearButton.setAccessibilityLabel(L10n.text("Clear shortcut for \(command.menuTitle)", "清除\(command.menuTitle)的快捷键"))
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.identifier = NSUserInterfaceItemIdentifier(command.rawValue)

        let restoreButton = SettingsListActionButton(
            icon: NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil),
            target: self,
            action: #selector(restoreShortcutDefault(_:))
        )
        restoreButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        restoreButton.toolTip = L10n.text("Restore Default", "恢复默认")
        restoreButton.setAccessibilityLabel(L10n.text("Restore default shortcut for \(command.menuTitle)", "恢复\(command.menuTitle)的默认快捷键"))
        restoreButton.translatesAutoresizingMaskIntoConstraints = false
        restoreButton.identifier = NSUserInterfaceItemIdentifier(command.rawValue)

        let separator = pageDivider()
        separator.identifier = .init("settingsRowDivider")

        row.addSubview(titleLabel)
        row.addSubview(captureButton)
        row.addSubview(metadataStack)
        row.addSubview(clearButton)
        row.addSubview(restoreButton)
        row.addSubview(separator)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: captureButton.leadingAnchor, constant: -16),

            metadataStack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metadataStack.trailingAnchor.constraint(lessThanOrEqualTo: captureButton.leadingAnchor, constant: -16),
            metadataStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            metadataStack.heightAnchor.constraint(equalToConstant: 22),

            captureButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -12),
            captureButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            captureButton.widthAnchor.constraint(equalToConstant: SettingsShortcutCaptureButton.columnWidth),

            restoreButton.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            restoreButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            restoreButton.widthAnchor.constraint(equalToConstant: 30),
            restoreButton.heightAnchor.constraint(equalToConstant: 30),

            clearButton.trailingAnchor.constraint(equalTo: restoreButton.leadingAnchor, constant: -6),
            clearButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 30),
            clearButton.heightAnchor.constraint(equalToConstant: 30),

            separator.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: row.bottomAnchor),

            row.heightAnchor.constraint(equalToConstant: 54),
        ])

        shortcutButtons[command] = captureButton
        shortcutDefaultLabels[command] = defaultLabel
        shortcutDefaultViews[command] = defaultView
        shortcutClearButtons[command] = clearButton
        shortcutRestoreButtons[command] = restoreButton
        return row
    }

    @objc
    private func clearShortcut(_ sender: NSButton) {
        guard let command = sender.identifier.flatMap({ ShortcutCommand(rawValue: $0.rawValue) }) else { return }
        updateShortcut(nil, for: command)
    }

    @objc
    private func restoreShortcutDefault(_ sender: NSButton) {
        guard let command = sender.identifier.flatMap({ ShortcutCommand(rawValue: $0.rawValue) }) else { return }
        updateShortcut(AppConfiguration.default.shortcuts.bindings[command], for: command)
    }

    @objc
    private func resetAllShortcuts(_ sender: Any?) {
        var updatedConfiguration = configuration
        updatedConfiguration.shortcuts = .default
        publishConfigurationIfChanged(updatedConfiguration)
    }

    private func updateShortcut(_ shortcut: KeyboardShortcut?, for command: ShortcutCommand) {
        guard isApplyingConfiguration == false else { return }

        if shortcut == ShortcutCommand.commandPaletteShortcut {
            setShortcutError(L10n.text("⌘K is reserved for Command Palette.", "⌘K 已保留用于命令面板。"))
            NSSound.beep()
            shortcutButtons[command]?.shortcut = configuration.shortcuts.bindings[command]
            return
        }

        if let shortcut,
           let conflict = configuration.shortcuts.bindings.first(where: { $0.key != command && $0.value == shortcut }) {
            setShortcutError(L10n.text(
                "“\(shortcut.displayString)” is already used by “\(conflict.key.menuTitle)”.",
                "“\(shortcut.displayString)” 已用于“\(conflict.key.menuTitle)”。"
            ))
            NSSound.beep()
            shortcutButtons[command]?.shortcut = configuration.shortcuts.bindings[command]
            return
        }

        setShortcutError("")
        var updatedConfiguration = configuration
        updatedConfiguration.shortcuts.bindings[command] = shortcut
        publishConfigurationIfChanged(updatedConfiguration)
    }

    private func setShortcutError(_ message: String) {
        shortcutsErrorLabel.stringValue = message
        shortcutsErrorLabel.isHidden = message.isEmpty
        if !message.isEmpty { SettingsChrome.apply(to: shortcutsErrorLabel) }
    }

    private func publishConfigurationIfChanged(_ updatedConfiguration: AppConfiguration) {
        guard updatedConfiguration != configuration else {
            apply(configuration: configuration)
            return
        }
        onConfigurationChanged?(updatedConfiguration)
    }

    private func selectItem(in popUpButton: NSPopUpButton, matching rawValue: String) {
        guard let item = popUpButton.itemArray.first(where: {
            ($0.representedObject as? String) == rawValue
        }) else {
            return
        }

        popUpButton.select(item)
    }
}

private final class SettingsListActionButton: NSButton {
    static let textWidth: CGFloat = 116
    private var isHovered = false

    init(label: String = "", icon: NSImage? = nil, target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        bezelStyle = .regularSquare
        isBordered = false
        focusRingType = .none
        font = .systemFont(ofSize: 13, weight: .medium)
        title = label
        image = icon
        imagePosition = icon == nil ? .noImage : .imageOnly
        self.target = target
        self.action = action
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width, height: 30)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func draw(_ dirtyRect: NSRect) {
        let inKeyWindow = window?.isKeyWindow == true
        let focused = inKeyWindow && window?.firstResponder === self
        // Use an outline so hover preserves the text contrast on custom window backgrounds.
        if isEnabled, let color = contentTintColor, inKeyWindow && (focused || isHighlighted || isHovered) {
            color.withAlphaComponent(focused ? 0.7 : isHighlighted ? 0.5 : 0.22).setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            outline.lineWidth = 1
            outline.stroke()
        }
        super.draw(dirtyRect)
    }
}
