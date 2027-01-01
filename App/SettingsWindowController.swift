import AppKit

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
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 780, height: 550)
        window.setContentSize(contentSize)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()

        super.init(window: window)

        settingsViewController.onConfigurationChanged = onConfigurationChanged
        bindReaderControls()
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
        replacement.loadViewIfNeeded()
        settingsViewController = replacement
        bindReaderControls()
        window.contentViewController = replacement
        window.title = L10n.text("Settings", "设置")
        window.setFrame(frame, display: true)
        replacement.selectPage(page)
        refreshChromeColors()
    }

    private func bindReaderControls() {
        settingsViewController.tabPlacement.onSelect = { [weak self] mode in
            guard let self, let reader = self.readerWindow,
                  self.documentStore?.windowWorkspace(for: reader.windowID) != nil else { return }
            reader.chooseTabPresentationMode(mode)
        }
        settingsViewController.navigatorPosition.target = self
        settingsViewController.navigatorPosition.action = #selector(selectNavigatorPosition(_:))
        settingsViewController.stackedSidebars.target = self
        settingsViewController.stackedSidebars.action = #selector(toggleStackedSidebars(_:))
        refreshTabPlacement()
    }

    @objc private func selectNavigatorPosition(_ sender: NSPopUpButton) {
        guard let readerWindowID, let value = sender.selectedItem?.representedObject as? String,
              let position = NavigatorPosition(rawValue: value) else { return }
        documentStore?.setNavigatorPosition(position, in: readerWindowID)
    }

    @objc private func toggleStackedSidebars(_ sender: SettingsSwitch) {
        guard let readerWindowID else { return }
        documentStore?.setStacksSidebars(sender.state == .on, in: readerWindowID)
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
        guard let readerWindowID, let documentStore, let workspace = documentStore.windowWorkspace(for: readerWindowID) else {
            settingsViewController.updateTabPlacement(nil)
            return
        }
        settingsViewController.updateTabPlacement(
            workspace.tabPresentationMode,
            position: documentStore.navigatorPosition(in: readerWindowID),
            stacked: documentStore.stacksSidebars(in: readerWindowID)
        )
    }

    func refreshChromeColors() {
        SettingsChrome.apply(to: settingsViewController.view)
        settingsViewController.refreshHighlights()
    }

    func selectPage(_ page: SettingsPage) {
        settingsViewController.selectPage(page)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        refreshChromeColors()
    }
}

private final class SettingsViewController: NSViewController, NSSearchFieldDelegate {
    var onConfigurationChanged: ((AppConfiguration) -> Void)?
    let tabPlacement = SettingsTabPlacementView()
    let navigatorPosition = SettingsPopUpButton()
    let stackedSidebars = SettingsSwitch(frame: .zero)

    private var configuration: AppConfiguration
    var language: AppLanguage { configuration.language }
    private(set) var selectedPage: SettingsPage = .general
    private var isApplyingConfiguration = false
    private var previewedThemes: ThemeSelection?

    private let workspace = SettingsWorkspaceView(frame: .zero)
    private var preview = SettingsReaderIllustration()

    private let toolsPage = SettingsToolsView(frame: .zero)
    private let libraryPage = SettingsLibraryView(frame: .zero)
    private let shortcutsContainer = NSView()
    private lazy var appearancePage = SettingsAppearanceView(
        mode: modePopUp, lightPreset: lightThemePopUp, darkPreset: darkThemePopUp,
        lightColors: makeBackgroundControls(isDark: false), darkColors: makeBackgroundControls(isDark: true)
    )
    private let shortcutsScrollView = NSScrollView()
    private let shortcutsContentView = SettingsContentView()
    private let shortcutsStackView = NSStackView()
    private let shortcutSearch = SettingsShortcutSearchView(frame: .zero)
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
    private let readingFocusCustomWidthSlider = ReaderSlider.readingFocusWidth()
    private let readingFocusCustomWidthValueLabel = NSTextField(labelWithString: "72%")
    private let readingFocusHeightSlider = ReaderSlider.readingFocusHeight()
    private let readingFocusHeightValueLabel = NSTextField(labelWithString: "96 pt")
    private let fitWidthSwitch = SettingsSwitch(frame: .zero)
    private let showPageCounterSwitch = SettingsSwitch(frame: .zero)
    private let showDocumentTitleOnSwitchSwitch = SettingsSwitch(frame: .zero)
    private let autoLockAfterFitTextWidthSwitch = SettingsSwitch(frame: .zero)
    private let autoSavePopUp = SettingsPopUpButton()
    private let highlightColors = SettingsHighlightColors()
    private let scrollSpeedSlider = ReaderSlider(
        "scrollSpeedSlider", value: AppConfiguration.default.reader.scrollSpeed, range: 0.5...3, tickInterval: 0.5
    )
    private let scrollSpeedValueLabel = NSTextField(labelWithString: "1.0×")
    private let seamlessPagesSwitch = SettingsSwitch(frame: .zero)
    private let paneStylePopUp = SettingsPopUpButton()
    private let toolbarVisibility = SettingsPopUpButton()
    private let toolbarPosition = SettingsPopUpButton()
    private let glassSwitch = SettingsSwitch(frame: .zero)
    private let leftSidebarWidthField = SettingsChrome.NumberField(frame: .zero)
    private let leftSidebarWidthStepper = NSStepper()
    private let leftSidebarWidthError = NSTextField(labelWithString: "")
    private let rightSidebarWidthField = SettingsChrome.NumberField(frame: .zero)
    private let rightSidebarWidthStepper = NSStepper()
    private let rightSidebarWidthError = NSTextField(labelWithString: "")
    private weak var editedSidebarWidthField: NSTextField?
    private let floatingOutlineHeightSlider = ReaderSlider(
        "floatingOutlineHeightSlider", value: AppConfiguration.default.layout.floatingOutlineHeight,
        range: AppConfiguration.Layout.minimumFloatingOutlineHeight...AppConfiguration.Layout.maximumFloatingOutlineHeight,
        tickInterval: 90
    )
    private let floatingOutlineHeightValueLabel = NSTextField(labelWithString: "360 pt")
    private let blankPageSwitch = SettingsSwitch(frame: .zero)
    private let blankPageCountSlider = ReaderSlider(
        "blankPageRecentCount",
        value: CGFloat(AppConfiguration.default.reader.blankPageRecentCount),
        range: CGFloat(AppConfiguration.Reader.blankPageRecentRange.lowerBound)...CGFloat(AppConfiguration.Reader.blankPageRecentRange.upperBound),
        tickInterval: 5
    )
    private let blankPageCountValueLabel = NSTextField(labelWithString: "\(AppConfiguration.default.reader.blankPageRecentCount)")
    private let autoCheckUpdatesSwitch = SettingsSwitch(frame: .zero)
    private let codexIntegrationSwitch = SettingsSwitch(frame: .zero)
    private var shortcutRows: [ShortcutCommand: SettingsShortcutRow] = [:]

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
        workspace.onSelect = { [weak self] in self?.selectPage($0) }
        var pages = buildFormPages()
        libraryPage.onChange = { [weak self] in self?.updateLibraryFolderURLs($0) }
        buildShortcutsPage()
        pages[.appearance] = SettingsForm.page([appearancePage])
        pages[.tools] = toolsPage
        toolsPage.onLayout = { [weak self] layout in
            guard let self else { return }
            var updated = self.configuration
            updated.commandLayout = layout
            self.publishConfigurationIfChanged(updated)
        }
        toolsPage.onShortcut = { [weak self] command, binding in self?.updateShortcut(binding, for: command) }
        toolsPage.onToolbar = { [weak self] options in
            guard let self else { return }
            var updated = self.configuration
            updated.layout.pdfToolbar = options
            self.publishConfigurationIfChanged(updated)
        }
        pages[.library] = libraryPage
        pages[.shortcuts] = shortcutsContainer
        workspace.install(pages)
        view = workspace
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

        for option in PDFToolbarOptions.Visibility.allCases {
            toolbarVisibility.addItem(withTitle: option.title)
            toolbarVisibility.lastItem?.representedObject = option.rawValue
        }
        for edge in PDFToolbarOptions.Edge.allCases {
            toolbarPosition.addItem(withTitle: edge.title)
            toolbarPosition.lastItem?.representedObject = edge.rawValue
        }
        for position in NavigatorPosition.allCases {
            navigatorPosition.addItem(withTitle: position == .left ? L10n.text("Left", "左侧") : L10n.text("Right", "右侧"))
            navigatorPosition.lastItem?.representedObject = position.rawValue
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

    func refreshHighlights() {
        highlightColors.apply(configuration.annotations.highlights)
    }

    func apply(configuration: AppConfiguration) {
        let onlyHighlights = configuration.onlyChangesHighlights(from: self.configuration)
        let shortcutsChanged = self.configuration.shortcuts != configuration.shortcuts
        self.configuration = configuration
        guard isViewLoaded else { return }

        isApplyingConfiguration = true
        defer { isApplyingConfiguration = false }
        refreshHighlights()
        toolsPage.update(configuration)
        if onlyHighlights { return }

        selectItem(in: languagePopUp, matching: configuration.language.rawValue)
        selectItem(in: modePopUp, matching: configuration.appearance.mode.rawValue)
        selectItem(in: lightThemePopUp, matching: configuration.appearance.lightTheme.rawValue)
        selectItem(in: darkThemePopUp, matching: configuration.appearance.darkTheme.rawValue)
        applyBackgroundControls()
        selectItem(in: displayModePopUp, matching: configuration.reader.defaultDisplayMode.rawValue)
        fitWidthSwitch.state = configuration.reader.fitWidthOnOpen ? .on : .off
        autoLockAfterFitTextWidthSwitch.state = configuration.reader.autoLockAfterFitTextWidth ? .on : .off
        showPageCounterSwitch.state = configuration.reader.showPageCounter ? .on : .off
        showDocumentTitleOnSwitchSwitch.state = configuration.reader.showDocumentTitleOnSwitch ? .on : .off
        seamlessPagesSwitch.state = configuration.reader.seamlessPages ? .on : .off
        scrollSpeedSlider.doubleValue = Double(configuration.reader.scrollSpeed)
        scrollSpeedValueLabel.stringValue = String(format: "%.1f×", scrollSpeedSlider.doubleValue)
        applyReadingFocusControls(configuration.reader.readingFocus)
        selectItem(in: autoSavePopUp, matching: configuration.annotations.autoSavePolicy.rawValue)
        selectItem(in: paneStylePopUp, matching: configuration.layout.paneStyle.rawValue)
        selectItem(in: toolbarVisibility, matching: configuration.layout.pdfToolbar.visibility.rawValue)
        selectItem(in: toolbarPosition, matching: configuration.layout.pdfToolbar.edge.rawValue)
        glassSwitch.state = configuration.layout.glassEnabled ? .on : .off
        workspace.updateLayout(configuration.layout)
        preview.paneStyle = configuration.layout.paneStyle
        preview.usesGlass = configuration.layout.usesGlass
        refreshPreviews()
        applySidebarWidthControls(configuration.layout)
        applyFloatingOutlineHeightControls(configuration.layout)
        blankPageSwitch.state = configuration.reader.showBlankPageActions ? .on : .off
        blankPageCountSlider.doubleValue = Double(configuration.reader.blankPageRecentCount)
        blankPageCountSlider.isEnabled = configuration.reader.showBlankPageActions
        blankPageCountValueLabel.stringValue = "\(configuration.reader.blankPageRecentCount)"
        blankPageCountValueLabel.alphaValue = configuration.reader.showBlankPageActions ? 1 : 0.45
        autoCheckUpdatesSwitch.state = configuration.updates.autoCheck ? .on : .off
        codexIntegrationSwitch.state = configuration.integrations.codexEnabled ? .on : .off
        setShortcutError("")
        resetAllShortcutsButton.isEnabled = configuration.shortcuts != .default
        libraryPage.update(configuration.library.folderURLs)

        if shortcutsChanged, !shortcutsStackView.arrangedSubviews.isEmpty {
            if shortcutSearch.hasQuery { rebuildShortcutRows() }
            applyShortcutRows(configuration)
        }
    }

    private func applyShortcutRows(_ configuration: AppConfiguration) {
        for (command, row) in shortcutRows {
            row.update(binding: configuration.shortcuts.bindings[command])
        }
        SettingsChrome.apply(to: shortcutsStackView)
    }

    func updateTabPlacement(_ mode: TabPresentationMode?, position: NavigatorPosition = .right, stacked: Bool = false) {
        tabPlacement.update(mode: mode)
        navigatorPosition.isEnabled = mode != nil
        stackedSidebars.isEnabled = mode == .verticalSidebar
        stackedSidebars.state = stackedSidebars.isEnabled && stacked ? .on : .off
        selectItem(in: navigatorPosition, matching: position.rawValue)
        preview.mode = mode ?? .verticalSidebar
        preview.navigatorPosition = position
        preview.stacksSidebars = stacked
        refreshPreviews()
    }

    private func refreshPreviews() {
        tabPlacement.updatePreview(preview)
        appearancePage.updateLayout(preview)
    }

    func selectPage(_ page: SettingsPage) {
        selectedPage = page
        // The full command list contains hundreds of controls. Build it on first visit.
        if page == .shortcuts, shortcutsStackView.arrangedSubviews.isEmpty {
            rebuildShortcutRows()
            applyShortcutRows(configuration)
        }
        workspace.select(page)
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
              let visibilityID = toolbarVisibility.selectedItem?.representedObject as? String,
              let visibility = PDFToolbarOptions.Visibility(rawValue: visibilityID),
              let edgeID = toolbarPosition.selectedItem?.representedObject as? String,
              let edge = PDFToolbarOptions.Edge(rawValue: edgeID),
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
        updatedConfiguration.reader.showDocumentTitleOnSwitch = showDocumentTitleOnSwitchSwitch.state == .on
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
        updatedConfiguration.layout.pdfToolbar = PDFToolbarOptions(visibility: visibility, edge: edge)
        updatedConfiguration.layout.glassEnabled = glassSwitch.state == .on
        updatedConfiguration.layout.floatingOutlineHeight = normalizedFloatingOutlineHeight(
            from: floatingOutlineHeightSlider
        )
        updatedConfiguration.reader.showBlankPageActions = blankPageSwitch.state == .on
        let recentCount = Int(blankPageCountSlider.doubleValue.rounded())
        updatedConfiguration.reader.blankPageRecentCount = min(
            max(recentCount, AppConfiguration.Reader.blankPageRecentRange.lowerBound),
            AppConfiguration.Reader.blankPageRecentRange.upperBound
        )
        blankPageCountValueLabel.stringValue = "\(updatedConfiguration.reader.blankPageRecentCount)"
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

    private func buildFormPages() -> [SettingsPage: NSView] {
        var pages: [SettingsPage: NSView] = [:]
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
        toolbarVisibility.identifier = .init("toolbarVisibility")
        toolbarPosition.identifier = .init("toolbarPosition")
        for selector in [toolbarVisibility, toolbarPosition] {
            selector.target = self
            selector.action = #selector(handleGeneralControlChanged(_:))
        }

        displayModePopUp.translatesAutoresizingMaskIntoConstraints = false
        displayModePopUp.identifier = NSUserInterfaceItemIdentifier("defaultDisplayModePopUp")
        displayModePopUp.target = self
        displayModePopUp.action = #selector(handleGeneralControlChanged(_:))

        readingFocusWidthPopUp.translatesAutoresizingMaskIntoConstraints = false
        readingFocusWidthPopUp.identifier = NSUserInterfaceItemIdentifier("readingFocusWidthPopUp")
        readingFocusWidthPopUp.setAccessibilityLabel(L10n.text("Reading focus width", "阅读聚焦宽度"))
        readingFocusWidthPopUp.target = self
        readingFocusWidthPopUp.action = #selector(handleReadingFocusControlChanged(_:))

        for slider in [readingFocusCustomWidthSlider, readingFocusHeightSlider] {
            slider.translatesAutoresizingMaskIntoConstraints = false
            slider.target = self
            slider.action = #selector(handleReadingFocusControlChanged(_:))
        }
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
        scrollSpeedSlider.target = self
        scrollSpeedSlider.action = #selector(handleGeneralControlChanged(_:))
        scrollSpeedSlider.toolTip = L10n.text("Base scrolling speed in continuous page layouts. Default: 1.0×.", "连续页面布局中的滚动速度，默认为 1.0×。")
        scrollSpeedValueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        scrollSpeedValueLabel.alignment = .right
        SettingsChrome.setTextStyle(.secondary, for: scrollSpeedValueLabel)
        scrollSpeedValueLabel.identifier = NSUserInterfaceItemIdentifier("scrollSpeedValueLabel")

        highlightColors.onChange = { [weak self] preferences in
            guard let self, !self.isApplyingConfiguration else { return }
            var updated = self.configuration
            updated.annotations.highlights = preferences
            self.publishConfigurationIfChanged(updated)
        }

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

        blankPageCountSlider.translatesAutoresizingMaskIntoConstraints = false
        blankPageCountSlider.target = self
        blankPageCountSlider.action = #selector(handleGeneralControlChanged(_:))
        blankPageCountSlider.setAccessibilityLabel(L10n.text("Number of recent PDFs", "最近 PDF 条数"))
        blankPageCountValueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        blankPageCountValueLabel.alignment = .right
        SettingsChrome.setTextStyle(.secondary, for: blankPageCountValueLabel)
        blankPageCountValueLabel.identifier = NSUserInterfaceItemIdentifier("blankPageRecentCountValueLabel")

        pages[.general] = SettingsForm.page([
            SettingsForm.section(L10n.text("Application", "应用"), rows: [
                SettingsForm.row(L10n.text("Language", "语言"), languagePopUp),
                formSwitch(L10n.text("Check for updates on launch", "启动时检查更新"),
                           autoCheckUpdatesSwitch),
            ]),
            SettingsForm.section(L10n.text("Blank page", "空白页"), rows: [
                formSwitch(L10n.text("Show Open PDF and recent files", "显示打开 PDF 和最近文件"),
                           blankPageSwitch, identifier: "showBlankPageActions"),
                SettingsForm.row(
                    L10n.text("Number of recent PDFs", "最近 PDF 条数"),
                    sliderControl(blankPageCountSlider, valueLabel: blankPageCountValueLabel)
                ),
            ]),
            SettingsForm.section(L10n.text("Annotations", "批注"), rows: highlightColors.rows() + [
                SettingsForm.row(L10n.text("Auto-save", "自动保存"), autoSavePopUp),
            ]),
            SettingsForm.section(L10n.text("Integrations", "集成"), rows: [
                formSwitch(L10n.text("Enable Codex integration", "启用 Codex 集成"),
                           codexIntegrationSwitch, identifier: "codexIntegrationCheckbox"),
            ]),
        ])
        let scrollSpeed = sliderControl(scrollSpeedSlider, valueLabel: scrollSpeedValueLabel)
        let focusCustomWidth = SettingsForm.row(
            L10n.text("Custom width", "自定义宽度"),
            sliderControl(readingFocusCustomWidthSlider, valueLabel: readingFocusCustomWidthValueLabel)
        )
        readingFocusCustomWidthRow = focusCustomWidth
        let focusHeight = sliderControl(readingFocusHeightSlider, valueLabel: readingFocusHeightValueLabel)
        pages[.reading] = SettingsForm.page([
            SettingsForm.section(L10n.text("Pages", "页面"), rows: [
                SettingsForm.row(L10n.text("Default display", "默认显示"), displayModePopUp),
                formSwitch(L10n.text("Fit width when opening a document", "打开文档时适应宽度"), fitWidthSwitch),
                formSwitch(L10n.text("Auto lock after fit text width", "适合文本宽度后自动锁定"),
                           autoLockAfterFitTextWidthSwitch, identifier: "autoLockAfterFitTextWidthCheckbox"),
                formSwitch(L10n.text("Remove gaps between pages", "移除页面间距"),
                           seamlessPagesSwitch, identifier: "seamlessPagesCheckbox"),
                formSwitch(L10n.text("Show page number at bottom right", "在右下角显示页码"),
                           showPageCounterSwitch, identifier: "showPageCounterCheckbox"),
                formSwitch(L10n.text("Show filename when switching PDFs", "切换 PDF 时在顶部显示文件名"),
                           showDocumentTitleOnSwitchSwitch, identifier: "showDocumentTitleOnSwitchCheckbox"),
                SettingsForm.row(L10n.text("Scroll speed", "滚动速度"), scrollSpeed),
            ]),
            SettingsForm.section(L10n.text("Reading focus", "阅读聚焦"), rows: [
                SettingsForm.row(L10n.text("Width", "宽度"), readingFocusWidthPopUp),
                focusCustomWidth,
                SettingsForm.row(L10n.text("Height", "高度"), focusHeight),
            ]),
        ])
        let panelHeight = SettingsFormMetrics.panelRowHeight
        var panelRows = [SettingsForm.row(L10n.text("Reading pane style", "阅读面板样式"), paneStylePopUp, minHeight: panelHeight)]
        if #available(macOS 26.0, *) {
            panelRows.append(formSwitch(L10n.text("Liquid Glass", "玻璃效果"), glassSwitch, identifier: "glassSwitch", minHeight: panelHeight))
        }
        toolbarVisibility.setAccessibilityLabel(L10n.text("Toolbar visibility", "工具栏显示方式"))
        toolbarPosition.setAccessibilityLabel(L10n.text("Toolbar position", "工具栏停靠位置"))
        let toolbarOptions = NSStackView(views: [toolbarVisibility, toolbarPosition])
        toolbarOptions.spacing = 2
        toolbarPosition.setContentHuggingPriority(.required, for: .horizontal)
        panelRows.append(SettingsForm.row(L10n.text("Toolbar", "工具栏"), toolbarOptions, minHeight: panelHeight))
        panelRows.append(sidebarWidthRow(L10n.text("Document sidebar width", "文档栏宽度"),
                                         leftSidebarWidthField, leftSidebarWidthStepper))
        panelRows.append(sidebarWidthRow(L10n.text("Navigator width", "导航栏宽度"),
                                         rightSidebarWidthField, rightSidebarWidthStepper))
        panelRows.append(SettingsForm.row(L10n.text("Floating outline max height", "浮动目录最大高度"),
                                          sliderControl(floatingOutlineHeightSlider, valueLabel: floatingOutlineHeightValueLabel),
                                          minHeight: panelHeight))

        navigatorPosition.identifier = .init("navigatorPositionPopUp")
        stackedSidebars.identifier = .init("stackedSidebarsSwitch")
        let stackedTitle = L10n.text("Stack tabs above navigator", "标签与导航栏上下排列")
        stackedSidebars.setAccessibilityLabel(stackedTitle)
        stackedSidebars.toolTip = L10n.text("Stacked tabs use the navigator’s width.", "上下排列时，侧栏标签使用导航栏宽度。")
        let sidebars = NSStackView(views: [
            SettingsForm.row(L10n.text("Navigator position", "导航栏位置"), navigatorPosition),
            SettingsForm.row(stackedTitle, stackedSidebars),
        ])
        sidebars.identifier = .init("settingsGroupSurface")
        sidebars.distribution = .fillEqually
        sidebars.spacing = 12
        pages[.layout] = SettingsForm.page([
            SettingsForm.section(L10n.text("Tabs in this window", "当前窗口的标签位置"), content: tabPlacement),
            SettingsForm.section(L10n.text("Sidebars in this window", "当前窗口的侧栏"), content: sidebars),
            SettingsForm.section(L10n.text("Panels", "面板"), rows: panelRows),
        ])
        return pages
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

    private func formSwitch(_ title: String, _ toggle: SettingsSwitch, identifier: String? = nil,
                            minHeight: CGFloat = SettingsFormMetrics.rowHeight) -> NSView {
        toggle.identifier = identifier.map { NSUserInterfaceItemIdentifier($0) }
        toggle.target = self
        toggle.action = #selector(handleGeneralControlChanged(_:))
        toggle.setAccessibilityLabel(title)
        return SettingsForm.row(title, toggle, minHeight: minHeight)
    }

    private func configureSidebarWidthField(_ field: NSTextField, identifier: String) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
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
            controls.trailingAnchor.constraint(equalTo: trailingControl.trailingAnchor, constant: -SettingsFormMetrics.valueInset),
            controls.topAnchor.constraint(equalTo: trailingControl.topAnchor),
            controls.bottomAnchor.constraint(equalTo: trailingControl.bottomAnchor),
        ])

        return SettingsForm.row(title, trailingControl, detail: error, minHeight: SettingsFormMetrics.panelRowHeight)
    }

    private func sliderControl(
        _ slider: NSSlider,
        valueLabel: NSTextField
    ) -> NSStackView {
        let stack = NSStackView(views: [slider, valueLabel])
        stack.distribution = .fill
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: SettingsFormMetrics.valueInset)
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
        if field === leftSidebarWidthField || field === rightSidebarWidthField {
            editedSidebarWidthField = field
            setSidebarWidthError(false, for: field)
        }
    }

    private func buildShortcutsPage() {
        shortcutSearch.onChange = { [weak self] in
            guard let self else { return }
            setShortcutError("")
            rebuildShortcutRows()
            applyShortcutRows(configuration)
            shortcutsContentView.scroll(.zero)
        }
        resetAllShortcutsButton.target = self
        resetAllShortcutsButton.action = #selector(resetAllShortcuts(_:))

        shortcutsErrorLabel.identifier = NSUserInterfaceItemIdentifier("shortcutsErrorLabel")
        shortcutsErrorLabel.font = .systemFont(ofSize: 12, weight: .medium)
        SettingsChrome.setTextStyle(.error, for: shortcutsErrorLabel)
        shortcutsErrorLabel.maximumNumberOfLines = 0
        shortcutsErrorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let messages = NSStackView(views: [shortcutsErrorLabel])
        messages.orientation = .vertical
        messages.alignment = .leading
        setShortcutError("")

        shortcutsStackView.orientation = .vertical
        shortcutsStackView.alignment = .leading
        shortcutsStackView.spacing = 16
        shortcutsStackView.translatesAutoresizingMaskIntoConstraints = false

        shortcutsContentView.addSubview(shortcutsStackView)
        for control in [shortcutSearch, resetAllShortcutsButton, messages, shortcutsScrollView] {
            control.translatesAutoresizingMaskIntoConstraints = false
            shortcutsContainer.addSubview(control)
        }
        shortcutsScrollView.identifier = .init("shortcutsScrollView")
        SettingsForm.configureVerticalScrollView(shortcutsScrollView, document: shortcutsContentView)
        NSLayoutConstraint.activate([
            shortcutSearch.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            shortcutSearch.topAnchor.constraint(equalTo: shortcutsContainer.topAnchor),
            shortcutSearch.trailingAnchor.constraint(equalTo: resetAllShortcutsButton.leadingAnchor, constant: -12),
            resetAllShortcutsButton.widthAnchor.constraint(equalToConstant: 76),
            resetAllShortcutsButton.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor, constant: -4),
            resetAllShortcutsButton.centerYAnchor.constraint(equalTo: shortcutSearch.centerYAnchor),
            messages.topAnchor.constraint(equalTo: shortcutSearch.bottomAnchor, constant: 7),
            messages.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            messages.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor),
            shortcutsScrollView.topAnchor.constraint(equalTo: messages.bottomAnchor, constant: 3),
            shortcutsScrollView.leadingAnchor.constraint(equalTo: shortcutsContainer.leadingAnchor),
            shortcutsScrollView.trailingAnchor.constraint(equalTo: shortcutsContainer.trailingAnchor),
            shortcutsScrollView.bottomAnchor.constraint(equalTo: shortcutsContainer.bottomAnchor),
            shortcutsStackView.leadingAnchor.constraint(equalTo: shortcutsContentView.leadingAnchor),
            shortcutsStackView.trailingAnchor.constraint(equalTo: shortcutsContentView.trailingAnchor, constant: -4),
            shortcutsStackView.topAnchor.constraint(equalTo: shortcutsContentView.topAnchor, constant: 5),
            shortcutsStackView.bottomAnchor.constraint(equalTo: shortcutsContentView.bottomAnchor, constant: -12),
        ])
    }

    private func rebuildShortcutRows() {
        shortcutsStackView.arrangedSubviews.forEach { view in
            shortcutsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        shortcutRows.removeAll(keepingCapacity: true)

        let matchingCommands = ShortcutCommand.allCases.filter {
            shortcutSearch.matches($0, binding: configuration.shortcuts.bindings[$0])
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
            let rows = sectionCommands.map { command in
                let row = SettingsShortcutRow(command: command) { [weak self] shortcut in
                    self?.updateShortcut(shortcut, for: command)
                }
                shortcutRows[command] = row
                return row
            }
            let group = SettingsForm.section(section.title, rows: rows)
            shortcutsStackView.addArrangedSubview(group)
            group.widthAnchor.constraint(equalTo: shortcutsStackView.widthAnchor).isActive = true
        }
    }

    private func updateLibraryFolderURLs(_ folderURLs: [URL]) {
        var updatedConfiguration = configuration
        updatedConfiguration.library.folderURLs = folderURLs
        publishConfigurationIfChanged(updatedConfiguration)
    }

    @objc
    private func resetAllShortcuts(_ sender: Any?) {
        var updatedConfiguration = configuration
        updatedConfiguration.shortcuts = .default
        publishConfigurationIfChanged(updatedConfiguration)
    }

    private func updateShortcut(_ shortcut: KeyboardShortcut?, for command: ShortcutCommand) {
        guard isApplyingConfiguration == false else { return }

        if shortcut == ShortcutCommand.commandPaletteShortcut || shortcut == ShortcutCommand.chordPrefix {
            setShortcutError(shortcut == ShortcutCommand.chordPrefix
                ? L10n.text("⌘K starts a two-step shortcut.", "⌘K 用于两段式快捷键。")
                : L10n.text("⇧⌘P is reserved for Command Palette.", "⇧⌘P 已保留用于命令面板。"))
            NSSound.beep()
            shortcutRows[command]?.update(binding: configuration.shortcuts.bindings[command])
            return
        }

        if let shortcut,
           let conflict = configuration.shortcuts.bindings.first(where: { $0.key != command && $0.value == shortcut }) {
            setShortcutError(L10n.text(
                "“\(shortcut.displayString)” is already used by “\(conflict.key.menuTitle)”.",
                "“\(shortcut.displayString)” 已用于“\(conflict.key.menuTitle)”。"
            ))
            NSSound.beep()
            shortcutRows[command]?.update(binding: configuration.shortcuts.bindings[command])
            return
        }

        setShortcutError("")
        var updatedConfiguration = configuration
        updatedConfiguration.shortcuts.bindings[command] = shortcut
        publishConfigurationIfChanged(updatedConfiguration)
    }

    private func setShortcutError(_ message: String) {
        toolsPage.showError(message)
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
