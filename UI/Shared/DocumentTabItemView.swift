import AppKit

enum TabChrome {
    static let titlebarHeight: CGFloat = 32
    static let headerSpacing: CGFloat = 4
    static let toolbarButtonSize: CGFloat = 28
    static let sidebarRowHeight: CGFloat = 30
    static let glassHeight: CGFloat = 26
    static let glassRadius: CGFloat = 8
    static let ruleThickness: CGFloat = 1.5
    static let selectionOpacity: CGFloat = 0.32
    static let hoverOpacity: CGFloat = 0.16
    static let ruleOpacity: CGFloat = 0.65
}

final class DocumentTabItemView: NSView {
    enum Style {
        case sidebar, titlebar
    }

    override var acceptsFirstResponder: Bool { true }
    private let style: Style
    static let minimumTitlebarWidth: CGFloat = 88
    private static let maximumTitlebarWidth: CGFloat = 196
    let sessionID: UUID
    private let selectButton = TabDragSourceButton(title: "", target: nil, action: nil)
    private let dirtyIndicator = NSView()
    private let groupIndicator = NSView()
    private let titleLabel = NSTextField()
    private let paneLabel = PaneNumberLabel(labelWithString: "")
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let selectionIndicator = NSView()
    private var glassSelection: NSView?
    var usesGlassSelection = false {
        didSet {
            guard oldValue != usesGlassSelection else { return }
            updateAppearance()
        }
    }
    private let contentStackView = NSStackView()
    private var isDirty: Bool
    private var isContinuousReadingMember: Bool
    private var isContinuousReadingLeader: Bool
    private let canStartContinuousReading: () -> Bool
    private var onSelect: ((UUID, NSEvent.ModifierFlags) -> Void)?
    private var onAlternateSelect: ((UUID) -> Void)?
    private var onClose: ((UUID) -> Void)?
    private var onRename: ((UUID, String) -> Void)?
    private var onContextMenu: ((UUID) -> Void)?
    private var onRevealInFinder: ((UUID) -> Void)?
    private let destinationMenu: (ShortcutCommand, UUID) -> NSMenu?
    private let configuration: () -> AppConfiguration
    private var onStartContinuousReading: ((UUID) -> Void)?
    private var onExitContinuousReading: ((UUID) -> Void)?
    private let onMergeSelected: (() -> Void)?
    private var selectionMark: NSImageView?
    var showsSelectionMark = false {
        didSet { if oldValue != showsSelectionMark { updateAppearance() } }
    }
    private var preEditTitle = ""
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?
    private var preferredWidthConstraint: NSLayoutConstraint?

    func setTitlebarWidth(_ width: CGFloat) {
        guard preferredWidthConstraint?.constant != width else { return }
        preferredWidthConstraint?.constant = width
    }

    var isSelected: Bool = false {
        didSet { updateAppearance() }
    }

    var isTabSelected: Bool = false {
        didSet { updateAppearance() }
    }

    var isEditing: Bool { titleLabel.isEditable }

    override var intrinsicContentSize: NSSize {
        guard style == .titlebar else { return super.intrinsicContentSize }
        let dirtyWidth: CGFloat = isDirty ? 12 : 0
        let groupWidth: CGFloat = isContinuousReadingMember ? 8 : 0
        let paneWidth = paneLabel.isHidden ? 0 : paneLabel.intrinsicContentSize.width + 6
        let width = titleLabel.intrinsicContentSize.width + dirtyWidth + groupWidth + paneWidth + 40
        return NSSize(width: min(max(width, Self.minimumTitlebarWidth), Self.maximumTitlebarWidth), height: TabChrome.titlebarHeight)
    }

    init(
        style: Style,
        sessionID: UUID,
        title: String,
        filename: String? = nil,
        isSelected: Bool,
        isTabSelected: Bool,
        isDirty: Bool,
        isContinuousReadingMember: Bool = false,
        isContinuousReadingLeader: Bool = false,
        canStartContinuousReading: @escaping () -> Bool = { false },
        dragPayload: TabDragPayload?,
        onSelect: @escaping (UUID, NSEvent.ModifierFlags) -> Void,
        onAlternateSelect: @escaping (UUID) -> Void,
        onClose: @escaping (UUID) -> Void,
        onRename: @escaping (UUID, String) -> Void,
        onContextMenu: @escaping (UUID) -> Void,
        onRevealInFinder: ((UUID) -> Void)?,
        destinationMenu: @escaping (ShortcutCommand, UUID) -> NSMenu?,
        configuration: @escaping () -> AppConfiguration,
        onStartContinuousReading: @escaping (UUID) -> Void,
        onExitContinuousReading: @escaping (UUID) -> Void,
        onMergeSelected: (() -> Void)? = nil
    ) {
        self.style = style
        self.sessionID = sessionID
        self.isDirty = isDirty
        self.isContinuousReadingMember = isContinuousReadingMember
        self.isContinuousReadingLeader = isContinuousReadingLeader
        self.canStartContinuousReading = canStartContinuousReading
        self.onSelect = onSelect
        self.onAlternateSelect = onAlternateSelect
        self.onClose = onClose
        self.onRename = onRename
        self.onContextMenu = onContextMenu
        self.onRevealInFinder = onRevealInFinder
        self.destinationMenu = destinationMenu
        self.configuration = configuration
        self.onStartContinuousReading = onStartContinuousReading
        self.onExitContinuousReading = onExitContinuousReading
        self.onMergeSelected = onMergeSelected
        super.init(frame: .zero)

        toolTip = filename
        titleLabel.toolTip = filename
        selectButton.toolTip = filename

        wantsLayer = true
        layer?.borderWidth = 0

        selectButton.dragPayload = dragPayload
        selectButton.dragPreviewView = self
        selectButton.isBordered = false
        selectButton.title = ""
        selectButton.bezelStyle = .regularSquare
        selectButton.focusRingType = .none
        selectButton.target = self
        selectButton.action = #selector(handleSelect)

        dirtyIndicator.wantsLayer = true
        dirtyIndicator.layer?.cornerRadius = 3
        dirtyIndicator.translatesAutoresizingMaskIntoConstraints = false
        dirtyIndicator.isHidden = !isDirty

        groupIndicator.wantsLayer = true
        groupIndicator.layer?.cornerRadius = 1
        groupIndicator.translatesAutoresizingMaskIntoConstraints = false
        groupIndicator.isHidden = !(isContinuousReadingMember || isContinuousReadingLeader)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.cell?.wraps = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.textColor = NightModeStyle.primaryTextColor
        titleLabel.backgroundColor = .clear
        titleLabel.delegate = self

        closeButton.identifier = NSUserInterfaceItemIdentifier("tabCloseButton")
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.text("Close Tab", "关闭标签"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        closeButton.toolTip = L10n.text("Close Tab", "关闭标签")
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.focusRingType = .none
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.contentTintColor = NightModeStyle.secondaryTextColor
        closeButton.setButtonType(.momentaryChange)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)
        closeButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        selectionIndicator.identifier = NSUserInterfaceItemIdentifier("tabSelectionIndicator")
        selectionIndicator.wantsLayer = true
        selectionIndicator.translatesAutoresizingMaskIntoConstraints = false

        paneLabel.identifier = .init("tabPaneNumbers")
        paneLabel.isHidden = true
        paneLabel.lineBreakMode = .byTruncatingTail
        paneLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let stack = contentStackView
        switch style {
        case .sidebar:
            [dirtyIndicator, titleLabel, paneLabel, closeButton].forEach(stack.addArrangedSubview)
        case .titlebar:
            [groupIndicator, dirtyIndicator, titleLabel, paneLabel, closeButton].forEach(stack.addArrangedSubview)
        }
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 6
        addSubview(selectButton)
        if style == .sidebar {
            addSubview(groupIndicator)
        }
        addSubview(stack)
        addSubview(selectionIndicator, positioned: .below, relativeTo: selectButton)
        selectButton.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        var constraints = [
            selectButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            selectButton.topAnchor.constraint(equalTo: topAnchor),
            selectButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: style == .titlebar ? TabChrome.headerSpacing : 0),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            dirtyIndicator.widthAnchor.constraint(equalToConstant: 6),
            dirtyIndicator.heightAnchor.constraint(equalToConstant: 6),
            closeButton.widthAnchor.constraint(equalToConstant: 16),
            closeButton.heightAnchor.constraint(equalToConstant: 16),
        ]

        switch style {
        case .sidebar:
            // Match the titlebar's active rule on the sidebar's leading edge.
            constraints += [
                groupIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
                groupIndicator.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                groupIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                groupIndicator.widthAnchor.constraint(equalToConstant: 2),
                heightAnchor.constraint(equalToConstant: TabChrome.sidebarRowHeight),
                selectionIndicator.leadingAnchor.constraint(equalTo: leadingAnchor),
                selectionIndicator.topAnchor.constraint(equalTo: topAnchor),
                selectionIndicator.bottomAnchor.constraint(equalTo: bottomAnchor),
                selectionIndicator.widthAnchor.constraint(equalToConstant: TabChrome.ruleThickness),
            ]
        case .titlebar:
            // A flush bottom rule anchors the active document to the titlebar plane.
            let preferredWidthConstraint = widthAnchor.constraint(equalToConstant: intrinsicContentSize.width)
            preferredWidthConstraint.priority = .init(rawValue: NSLayoutConstraint.Priority.defaultHigh.rawValue + 1)
            self.preferredWidthConstraint = preferredWidthConstraint
            constraints += [
                preferredWidthConstraint,
                widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumTitlebarWidth),
                widthAnchor.constraint(lessThanOrEqualToConstant: Self.maximumTitlebarWidth),
                groupIndicator.widthAnchor.constraint(equalToConstant: 2),
                groupIndicator.heightAnchor.constraint(equalToConstant: 14),
                selectionIndicator.leadingAnchor.constraint(equalTo: leadingAnchor),
                selectionIndicator.trailingAnchor.constraint(equalTo: trailingAnchor),
                selectionIndicator.bottomAnchor.constraint(equalTo: bottomAnchor),
                selectionIndicator.heightAnchor.constraint(equalToConstant: TabChrome.ruleThickness),
            ]
        }
        NSLayoutConstraint.activate(constraints)

        self.isSelected = isSelected
        self.isTabSelected = isTabSelected
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc
    private func handleSelect() {
        let modifierFlags = NSApp.currentEvent?.modifierFlags.intersection([.command, .shift, .option, .control]) ?? []
        let isAlternate = modifierFlags.contains(.option)
        if isAlternate {
            onAlternateSelect?(sessionID)
        } else {
            window?.makeFirstResponder(self)
            onSelect?(sessionID, modifierFlags)
        }
    }

    @objc
    private func handleClose() {
        onClose?(sessionID)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if titleLabel.isEditable {
            return super.hitTest(point)
        }

        let localPoint = convert(point, from: superview)
        let closePoint = closeButton.convert(localPoint, from: self)
        if closeButton.isEnabled, closeButton.bounds.contains(closePoint) {
            return closeButton
        }
        return selectButton
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?(sessionID)
        let menu = NSMenu()
        let config = configuration()
        let visible = config.commandLayout.visible(.tabMenu)
        if visible.contains(.moveToWindow), let windows = destinationMenu(.moveToWindow, sessionID) {
            let moveItem = NSMenuItem(title: L10n.text("Move to Window", "移至窗口"), action: nil, keyEquivalent: "")
            moveItem.submenu = windows
            menu.addItem(moveItem.bind(.moveToWindow))
        }
        if onRevealInFinder != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let revealItem = NSMenuItem(
                title: ShortcutCommand.openContainingFolder.menuTitle,
                action: #selector(handleRevealInFinder),
                keyEquivalent: ""
            )
            revealItem.target = self
            menu.addItem(revealItem.bind(.openContainingFolder))
        }
        if visible.contains(.openWith), let openWithMenu = destinationMenu(.openWith, sessionID) {
            let openWithItem = NSMenuItem(title: L10n.text("Open With", "打开方式"), action: nil, keyEquivalent: "")
            openWithItem.submenu = openWithMenu
            menu.addItem(openWithItem.bind(.openWith))
        }
        // Right-clicking can replace the selection and rebuild tab views. Read
        // eligibility now so this menu reflects that selection rather than an old row.
        let canStart = canStartContinuousReading()
        let canExit = isContinuousReadingMember || isContinuousReadingLeader
        if (canStart || canExit), !menu.items.isEmpty { menu.addItem(.separator()) }
        if canStart {
            if onMergeSelected != nil {
                let merge = NSMenuItem(title: L10n.text("Merge Selected PDFs…", "合并所选 PDF…"),
                                       action: #selector(mergeSelected), keyEquivalent: "")
                merge.target = self
                merge.identifier = .init("mergeSelectedPDFs")
                merge.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                menu.addItem(merge.bind(.mergePDFs))
            }
            let item = NSMenuItem(title: ShortcutCommand.startContinuousReading.menuTitle,
                                  action: #selector(handleStartContinuousReading), keyEquivalent: "")
            item.target = self
            menu.addItem(item.bind(.startContinuousReading))
        }
        if canExit {
            let item = NSMenuItem(title: ShortcutCommand.exitContinuousReading.menuTitle,
                                  action: #selector(handleExitContinuousReading), keyEquivalent: "")
            item.target = self
            menu.addItem(item.bind(.exitContinuousReading))
        }
        config.arrange(menu, for: .tabMenu)
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func mergeSelected() { onMergeSelected?() }

    @objc
    private func handleStartContinuousReading() {
        onStartContinuousReading?(sessionID)
    }

    @objc
    private func handleExitContinuousReading() {
        onExitContinuousReading?(sessionID)
    }

    @objc
    private func handleRevealInFinder() {
        onRevealInFinder?(sessionID)
    }

    func beginEditing() {
        guard titleLabel.isEditable == false else { return }
        preEditTitle = titleLabel.stringValue
        titleLabel.isEditable = true
        titleLabel.isSelectable = true
        titleLabel.isBezeled = true
        titleLabel.drawsBackground = true
        updateAppearance()
        window?.makeFirstResponder(titleLabel)
        updateAppearance()
        titleLabel.currentEditor()?.selectAll(nil)
    }

    func finishEditing() {
        guard isEditing else { return }
        if let editor = titleLabel.currentEditor() { titleLabel.stringValue = editor.string }
        commitEditing()
        window?.makeFirstResponder(nil)
    }

    private func commitEditing() {
        guard titleLabel.isEditable else { return }
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.backgroundColor = .clear

        let newTitle = titleLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard newTitle.isEmpty == false, newTitle != preEditTitle else {
            titleLabel.stringValue = preEditTitle
            updateAppearance()
            return
        }
        titleLabel.stringValue = newTitle
        updateAppearance()
        let onRename = self.onRename
        let sessionID = self.sessionID
        DispatchQueue.main.async {
            onRename?(sessionID, newTitle)
        }
    }

    private func cancelEditing() {
        titleLabel.stringValue = preEditTitle
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.backgroundColor = .clear
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func refreshChromeColors() {
        closeButton.toolTip = L10n.text("Close Tab", "关闭标签")
        closeButton.setAccessibilityLabel(closeButton.toolTip)
        updateAppearance()
    }

    func updateState(
        isSelected: Bool, isTabSelected: Bool, isDirty: Bool,
        isContinuousReadingMember: Bool, isContinuousReadingLeader: Bool
    ) {
        self.isSelected = isSelected
        self.isTabSelected = isTabSelected
        self.isDirty = isDirty
        self.isContinuousReadingMember = isContinuousReadingMember
        self.isContinuousReadingLeader = isContinuousReadingLeader
        dirtyIndicator.isHidden = !isDirty
        groupIndicator.isHidden = !(isContinuousReadingMember || isContinuousReadingLeader)
        if style == .titlebar {
            invalidateIntrinsicContentSize()
        }
        updateAppearance()
    }

    func setPaneNumbers(_ numbers: [Int], focused: Int?) {
        paneLabel.configure(numbers, focused: focused)
        invalidateIntrinsicContentSize()
    }

    private func updateSelectionBackground() {
        layer?.cornerRadius = usesGlassSelection ? TabChrome.glassRadius : 0
        selectionIndicator.isHidden = !isSelected || usesGlassSelection
        guard #available(macOS 26.0, *), usesGlassSelection, isSelected else {
            glassSelection?.removeFromSuperview()
            glassSelection = nil
            return
        }
        if glassSelection == nil {
            glassSelection = NSGlassEffectView.selection(
                in: self, alignedWith: contentStackView,
                identifier: style == .sidebar ? "sidebarTabGlass" : "titlebarTabGlass"
            )
        }
        (glassSelection as? NSGlassEffectView)?.refreshSelectionTint()
    }

    private func updateAppearance() {
        // Keep the close slot stable while hidden; its hit area belongs to selection.
        let showsMark = showsSelectionMark && !isHovered && !isEditing
        let showsCloseButton = !showsMark && (isSelected || isHovered || isEditing)
        if showsMark && selectionMark == nil {
            let mark = NSImageView()
            mark.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: L10n.text("Selected", "已选择"))
            mark.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
            mark.translatesAutoresizingMaskIntoConstraints = false
            addSubview(mark)
            NSLayoutConstraint.activate([
                mark.centerXAnchor.constraint(equalTo: closeButton.centerXAnchor),
                mark.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            ])
            selectionMark = mark
        }
        selectionMark?.isHidden = !showsMark
        closeButton.alphaValue = showsCloseButton ? 1 : 0
        closeButton.isEnabled = showsCloseButton
        closeButton.setAccessibilityHidden(!showsCloseButton)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            updateSelectionBackground()
            paneLabel.refreshColors()
            let leadingInset: CGFloat = isContinuousReadingMember ? (style == .sidebar ? 24 : 12) : 9
            contentStackView.edgeInsets = NSEdgeInsets(top: 0, left: leadingInset, bottom: 0, right: 6)
            if glassSelection != nil {
                layer?.backgroundColor = NSColor.clear.cgColor
            } else if isSelected {
                layer?.backgroundColor = style == .titlebar
                    ? NightModeStyle.readerBackdropColor.cgColor
                    : SplitViewController.selectedChromeBackgroundColor.withAlphaComponent(TabChrome.selectionOpacity).cgColor
            } else if isTabSelected {
                layer?.backgroundColor = SplitViewController.selectedChromeBackgroundColor
                    .withAlphaComponent(0.3)
                    .cgColor
            } else if isHovered {
                layer?.backgroundColor = SplitViewController.selectedChromeBackgroundColor
                    .withAlphaComponent(TabChrome.hoverOpacity)
                    .cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
            layer?.borderColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            selectionIndicator.layer?.backgroundColor = NightModeStyle.secondaryTextColor.withAlphaComponent(TabChrome.ruleOpacity).cgColor
            let indicator = NightModeStyle.annotationBarColor(for: .pink, appearance: effectiveAppearance)
            dirtyIndicator.layer?.backgroundColor = indicator.cgColor
            groupIndicator.layer?.backgroundColor = isContinuousReadingLeader
                ? indicator.cgColor
                : SplitViewController.chromeStrokeColor.withAlphaComponent(0.75).cgColor
            titleLabel.textColor = isSelected || isTabSelected || titleLabel.isEditable
                ? NightModeStyle.primaryTextColor
                : NightModeStyle.secondaryTextColor
            titleLabel.backgroundColor = titleLabel.isEditable ? NightModeStyle.readerBackdropColor : .clear
            selectionMark?.contentTintColor = NightModeStyle.primaryTextColor
            closeButton.contentTintColor = isSelected
                ? NightModeStyle.secondaryTextColor
                : NightModeStyle.tertiaryTextColor
            if let editor = titleLabel.currentEditor() as? NSTextView {
                editor.textColor = NightModeStyle.primaryTextColor
                editor.backgroundColor = NightModeStyle.readerBackdropColor
                editor.insertionPointColor = NightModeStyle.primaryTextColor
                editor.selectedTextAttributes = [
                    .backgroundColor: SplitViewController.selectedChromeBackgroundColor,
                    .foregroundColor: NightModeStyle.primaryTextColor,
                ]
            }
        }
    }
}

extension DocumentTabItemView: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        commitEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelEditing()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            titleLabel.stringValue = textView.string
            commitEditing()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }
}

#if DEBUG
extension DocumentTabItemView {
    var testingIsEditing: Bool {
        titleLabel.isEditable
    }
}
#endif
