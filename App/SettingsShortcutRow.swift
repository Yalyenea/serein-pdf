import AppKit

final class SettingsShortcutRow: NSView {
    private let captureButton = SettingsShortcutCaptureButton(frame: .zero)
    private let clearButton = SettingsListActionButton(icon: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil))
    private let restoreButton = SettingsListActionButton(icon: NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil))
    private let metadataStack = NSStackView()
    private let defaultBinding: KeyboardShortcut?
    private let hasBuiltInSequence: Bool
    private lazy var rowHeight = heightAnchor.constraint(equalToConstant: SettingsFormMetrics.rowHeight)

    init(command: ShortcutCommand, onChange: @escaping (KeyboardShortcut?) -> Void) {
        defaultBinding = AppConfiguration.default.shortcuts.bindings[command]
        hasBuiltInSequence = command.builtInShortcutSequence != nil
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        identifier = .init("shortcutRow.\(command.rawValue)")
        let titleLabel = NSTextField(labelWithString: command.menuTitle)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.toolTip = command.menuTitle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        captureButton.translatesAutoresizingMaskIntoConstraints = false
        captureButton.identifier = NSUserInterfaceItemIdentifier("shortcutCapture.\(command.rawValue)")
        captureButton.setAccessibilityLabel(L10n.text("Edit shortcut for \(command.menuTitle)", "编辑\(command.menuTitle)的快捷键"))
        captureButton.onShortcutCaptured = onChange

        let defaultLabel = NSTextField(labelWithString: "")
        defaultLabel.font = .systemFont(ofSize: 11.5)
        SettingsChrome.setTextStyle(.tertiary, for: defaultLabel)
        defaultLabel.lineBreakMode = .byTruncatingTail
        defaultLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        defaultLabel.translatesAutoresizingMaskIntoConstraints = false

        let defaultView = ShortcutSequenceView()
        defaultView.identifier = NSUserInterfaceItemIdentifier("shortcutDefault.\(command.rawValue)")
        if let defaultBinding {
            defaultLabel.stringValue = L10n.text("Default", "默认")
            defaultView.configure(sequences: [KeyboardShortcutSequence([defaultBinding])])
        } else if command.builtInShortcutSequence != nil {
            defaultLabel.stringValue = L10n.text("Direct shortcut optional", "可选直接快捷键")
        } else {
            defaultLabel.stringValue = L10n.text("No default shortcut", "无默认快捷键")
        }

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
        metadataViews.forEach(metadataStack.addArrangedSubview)
        metadataStack.orientation = .horizontal
        metadataStack.alignment = .centerY
        metadataStack.spacing = 6
        metadataStack.translatesAutoresizingMaskIntoConstraints = false
        metadataStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        clearButton.toolTip = L10n.text("Clear Shortcut", "清除快捷键")
        clearButton.setAccessibilityLabel(L10n.text("Clear shortcut for \(command.menuTitle)", "清除\(command.menuTitle)的快捷键"))
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.identifier = NSUserInterfaceItemIdentifier(command.rawValue)

        restoreButton.target = self
        restoreButton.action = #selector(restoreShortcutDefault)
        restoreButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        restoreButton.toolTip = L10n.text("Restore Default", "恢复默认")
        restoreButton.setAccessibilityLabel(L10n.text("Restore default shortcut for \(command.menuTitle)", "恢复\(command.menuTitle)的默认快捷键"))
        restoreButton.translatesAutoresizingMaskIntoConstraints = false
        restoreButton.identifier = NSUserInterfaceItemIdentifier(command.rawValue)

        let separator = SettingsForm.divider()
        separator.identifier = .init("settingsRowDivider")

        let labels = NSStackView(views: [titleLabel, metadataStack])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.detachesHiddenViews = true
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labels)
        addSubview(captureButton)
        addSubview(clearButton)
        addSubview(restoreButton)
        addSubview(separator)

        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: leadingAnchor),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: captureButton.leadingAnchor, constant: -16),

            captureButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -12),
            captureButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            captureButton.widthAnchor.constraint(equalToConstant: SettingsShortcutCaptureButton.columnWidth),

            restoreButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            restoreButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            restoreButton.widthAnchor.constraint(equalToConstant: 30),
            restoreButton.heightAnchor.constraint(equalToConstant: 30),

            clearButton.trailingAnchor.constraint(equalTo: restoreButton.leadingAnchor, constant: -6),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 30),
            clearButton.heightAnchor.constraint(equalToConstant: 30),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),

            rowHeight,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(binding: KeyboardShortcut?) {
        let changed = binding != defaultBinding
        captureButton.shortcut = binding
        clearButton.isEnabled = binding != nil
        restoreButton.isEnabled = changed
        let needsDetail = changed || hasBuiltInSequence
        metadataStack.isHidden = !needsDetail
        rowHeight.constant = needsDetail ? 54 : SettingsFormMetrics.rowHeight
    }

    @objc private func clearShortcut() { captureButton.onShortcutCaptured?(nil) }
    @objc private func restoreShortcutDefault() { captureButton.onShortcutCaptured?(defaultBinding) }
}
