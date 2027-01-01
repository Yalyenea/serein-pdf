import AppKit

final class SettingsShortcutRow: NSView {
    private let captureButton = SettingsShortcutCaptureButton(frame: .zero)
    private let clearButton = SettingsListActionButton(icon: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil))
    private let restoreButton = SettingsListActionButton(icon: NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil))
    private let defaultBinding: KeyboardShortcut?
    private var secondarySequence: ShortcutSequenceView?

    init(command: ShortcutCommand, onChange: @escaping (KeyboardShortcut?) -> Void) {
        defaultBinding = AppConfiguration.default.shortcuts.bindings[command]
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        identifier = .init("shortcutRow.\(command.rawValue)")
        let titleLabel = NSTextField(labelWithString: command.annotationMarkupType?.modeTitle ?? command.menuTitle)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.toolTip = command.menuTitle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        captureButton.translatesAutoresizingMaskIntoConstraints = false
        captureButton.identifier = NSUserInterfaceItemIdentifier("shortcutCapture.\(command.rawValue)")
        captureButton.setAccessibilityLabel(L10n.text("Edit shortcut for \(command.menuTitle)", "编辑\(command.menuTitle)的快捷键"))
        captureButton.onShortcutCaptured = onChange

        let labels = NSStackView(views: [titleLabel])
        labels.spacing = 10
        labels.alignment = .centerY
        labels.translatesAutoresizingMaskIntoConstraints = false
        if let sequence = command.settingsShortcutSequence {
            captureButton.builtIn = sequence
            let builtIn = ShortcutSequenceView()
            secondarySequence = builtIn
            builtIn.identifier = .init("shortcutBuiltIn.\(command.rawValue)")
            builtIn.configure(sequences: [sequence])
            builtIn.toolTip = L10n.text("Built-in shortcut", "内置快捷键")
            labels.addArrangedSubview(builtIn)
        }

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

        clearButton.alphaValue = 0
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil))
        addSubview(labels)
        addSubview(captureButton)
        addSubview(clearButton)
        addSubview(restoreButton)

        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: captureButton.leadingAnchor, constant: -16),

            captureButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -4),
            captureButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            captureButton.widthAnchor.constraint(equalToConstant: SettingsShortcutCaptureButton.columnWidth),

            restoreButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            restoreButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            restoreButton.widthAnchor.constraint(equalToConstant: 30),
            restoreButton.heightAnchor.constraint(equalToConstant: 30),

            clearButton.trailingAnchor.constraint(equalTo: restoreButton.leadingAnchor, constant: -2),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 30),
            clearButton.heightAnchor.constraint(equalToConstant: 30),

            heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(binding: KeyboardShortcut?) {
        let changed = binding != defaultBinding
        captureButton.shortcut = binding
        secondarySequence?.isHidden = binding == nil
        clearButton.isEnabled = binding != nil
        restoreButton.isEnabled = changed
        restoreButton.isHidden = !changed
        if let defaultBinding {
            restoreButton.toolTip = L10n.text("Restore", "恢复默认") + " " + defaultBinding.displayString
        }
        clearButton.isHidden = binding == nil
    }

    override func mouseEntered(with event: NSEvent) { clearButton.alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { clearButton.alphaValue = 0 }

    @objc private func clearShortcut() { captureButton.onShortcutCaptured?(nil) }
    @objc private func restoreShortcutDefault() { captureButton.onShortcutCaptured?(defaultBinding) }
}
