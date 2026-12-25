import AppKit

final class SettingsShortcutCaptureButton: NSButton {
    static let columnWidth: CGFloat = 122
    private let shortcutView = ShortcutSequenceView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isFocused = false
    private var isCapturing = false {
        didSet {
            guard isCapturing != oldValue else { return }
            updateDisplay()
            SettingsChrome.apply(to: self)
        }
    }

    var shortcut: KeyboardShortcut? {
        didSet { if shortcut != oldValue { updateKeys() } }
    }
    var builtIn: KeyboardShortcutSequence? {
        didSet { if builtIn != oldValue { updateKeys() } }
    }

    private func updateKeys() {
        let sequence = shortcut.map { KeyboardShortcutSequence([$0]) } ?? builtIn
        shortcutView.configure(sequences: sequence.map { [$0] } ?? [])
        updateDisplay()
        SettingsChrome.apply(to: self)
    }

    var onShortcutCaptured: ((KeyboardShortcut?) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.columnWidth, height: 30)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        focusRingType = .none
        clipsToBounds = true
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(beginCapture(_:))
        wantsLayer = true
        layer?.cornerRadius = 6
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil))

        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setAccessibilityHidden(true)
        for content in [shortcutView, statusLabel] {
            addSubview(content)
            NSLayoutConstraint.activate([
                content.centerXAnchor.constraint(equalTo: centerXAnchor),
                content.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        let bindEscapeTitle = L10n.text("Set to Esc", "设为 Esc")
        let options = NSMenu()
        let bindEscapeItem = NSMenuItem(title: bindEscapeTitle, action: #selector(bindEscapeFromMenu(_:)), keyEquivalent: "")
        bindEscapeItem.target = self
        options.addItem(bindEscapeItem)
        menu = options
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: bindEscapeTitle, target: self, selector: #selector(bindEscape)),
        ])
        updateDisplay()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    @objc private func beginCapture(_ sender: Any?) {
        guard window?.makeFirstResponder(self) == true else { return }
        isCapturing = true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        isFocused = true
        SettingsChrome.apply(to: self)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        isFocused = false
        if isCapturing {
            isCapturing = false
        } else {
            SettingsChrome.apply(to: self)
        }
        return true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        SettingsChrome.apply(to: self)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        SettingsChrome.apply(to: self)
    }

    override func keyDown(with event: NSEvent) {
        guard isCapturing else {
            super.keyDown(with: event)
            return
        }

        let modifiers = Set(KeyboardShortcutModifier.allCases.filter { event.modifierFlags.contains($0.eventModifier) })
        let key = KeyboardShortcut.keyToken(for: event)
        // Bare Esc cancels recording. The context menu can explicitly bind it.
        if modifiers.isEmpty, event.keyCode == 53 || key == "escape" {
            isCapturing = false
            return
        }
        if modifiers.isEmpty, [51, 117].contains(Int(event.keyCode)) {
            finishCapture(with: nil)
            return
        }
        guard let key, KeyboardShortcut.isSupportedKeyToken(key) else {
            NSSound.beep()
            return
        }
        finishCapture(with: KeyboardShortcut(key: key, modifiers: modifiers))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isCapturing else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    func refreshChromeColors(
        text: NSColor,
        hover: (text: NSColor, background: NSColor),
        recording: (text: NSColor, background: NSColor)
    ) {
        let style = isCapturing ? recording : isHovered ? hover : (text: text, background: NSColor.clear)
        layer?.backgroundColor = style.background.cgColor
        layer?.borderWidth = isFocused || isCapturing ? 1 : 0
        layer?.borderColor = style.text.withAlphaComponent(0.5).cgColor
        statusLabel.textColor = style.text
        shortcutView.refreshChromeColors(style.text)
    }

    @objc private func bindEscapeFromMenu(_ sender: NSMenuItem) { _ = bindEscape() }

    @objc private func bindEscape() -> Bool {
        guard isEnabled, onShortcutCaptured != nil else { return false }
        finishCapture(with: KeyboardShortcut(key: "escape", modifiers: []))
        return true
    }

    private func finishCapture(with shortcut: KeyboardShortcut?) {
        isCapturing = false
        onShortcutCaptured?(shortcut)
    }

    private func updateDisplay() {
        let status = isCapturing ? L10n.text("Press keys…", "请按键…") : "—"
        shortcutView.isHidden = isCapturing || (shortcut == nil && builtIn == nil)
        shortcutView.setAccessibilityHidden(true)
        statusLabel.stringValue = status
        statusLabel.isHidden = !shortcutView.isHidden
        setAccessibilityValue(isCapturing ? status : shortcut?.displayString ?? builtIn?.displayString ?? status)
        let cancelHelp = L10n.text("Press Esc to cancel.", "按 Esc 取消。")
        let help = builtIn != nil && shortcut == nil
            ? L10n.text("Click to add a direct shortcut.", "点击添加单段快捷键。")
            : L10n.text("Click to record. Right-click to set to Esc.", "点击录制，右键设为 Esc。")
        toolTip = isCapturing ? cancelHelp : help
        setAccessibilityHelp(isCapturing ? cancelHelp : L10n.text("Choose Set to Esc in Actions.", "在操作中选择设为 Esc。"))
    }
}
