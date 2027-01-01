import AppKit

/// The search bar owns key capture only while it is first responder.
/// Clicking the text field or a binding returns keyboard handling to AppKit.
final class SettingsShortcutSearchView: NSView, NSSearchFieldDelegate {
    private let field = SettingsChrome.SearchField(frame: .zero)
    private let keyboard = SettingsListActionButton(icon: NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil))
    private var strokes: [KeyboardShortcut] = []
    var onChange: (() -> Void)?
    var isSearching: Bool { keyboard.state == .on || field.currentEditor() != nil }
    var hasQuery: Bool { !field.stringValue.isEmpty }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("shortcutSearchBar")
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        field.identifier = .init("shortcutSearchField")
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        field.focusRingType = .none
        field.setAccessibilityLabel(L10n.text("Search shortcuts", "搜索快捷键"))
        keyboard.identifier = .init("shortcutSearchKeyboard")
        keyboard.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        keyboard.target = self
        keyboard.action = #selector(toggleKeyboard)
        keyboard.refusesFirstResponder = true
        keyboard.wantsLayer = true
        keyboard.layer?.cornerRadius = 5
        for control in [field, keyboard] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.heightAnchor.constraint(equalToConstant: 30),
            field.trailingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: -2),
            keyboard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            keyboard.centerYAnchor.constraint(equalTo: centerYAnchor),
            keyboard.widthAnchor.constraint(equalToConstant: 32),
            keyboard.heightAnchor.constraint(equalToConstant: 24),
        ])
        updateMode(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func matches(_ command: ShortcutCommand, binding: KeyboardShortcut?) -> Bool {
        guard !strokes.isEmpty else {
            return command.matchesShortcutSearch(field.stringValue, binding: binding)
        }
        if command == .switchCurrentTheme, strokes == [ShortcutCommand.chordPrefix, KeyboardShortcut(key: "t", modifiers: [])] {
            return true
        }
        return (strokes.count == 1 && strokes.first == binding)
            || command.settingsShortcutSequence?.strokes.starts(with: strokes) == true
    }

    func controlTextDidChange(_ obj: Notification) {
        strokes.removeAll()
        onChange?()
    }

    func controlTextDidBeginEditing(_ obj: Notification) { SettingsChrome.apply(to: self) }
    func controlTextDidEndEditing(_ obj: Notification) { SettingsChrome.apply(to: self) }

    @objc private func toggleKeyboard() {
        if window?.firstResponder === self {
            clearKeyboardSearch()
        } else if window?.makeFirstResponder(self) == true {
            if hasQuery { setStrokes([]) }
        }
    }

    private func clearKeyboardSearch() {
        setStrokes([])
        window?.makeFirstResponder(field)
    }

    private func setStrokes(_ keys: [KeyboardShortcut]) {
        strokes = keys
        field.stringValue = keys.map(\.displayString).joined(separator: " → ")
        onChange?()
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        updateMode(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        updateMode(false)
        return true
    }

    private func updateMode(_ recording: Bool) {
        keyboard.state = recording ? .on : .off
        keyboard.image = NSImage(systemSymbolName: recording ? "keyboard.fill" : "keyboard", accessibilityDescription: nil)
        let label = recording ? L10n.text("Stop recording", "停止录制") : L10n.text("Search by key", "按键搜索")
        keyboard.toolTip = label
        keyboard.setAccessibilityLabel(label)
        field.placeholderString = recording ? L10n.text("Press keys…", "按下快捷键…") : L10n.text("Search shortcuts", "搜索快捷键")
        SettingsChrome.apply(to: self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, let window else { return false }
        if window.firstResponder === self {
            keyDown(with: event)
            return true
        }
        if !(window.firstResponder is SettingsShortcutCaptureButton),
           KeyboardShortcut(key: "f", modifiers: [.command]).matches(event: event) {
            field.selectText(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat else { return }
        if event.keyCode == 53 { clearKeyboardSearch(); return }
        if event.keyCode == 51 { setStrokes([]); return }
        guard let key = KeyboardShortcut.keyToken(for: event), KeyboardShortcut.isSupportedKeyToken(key) else { return }
        let modifiers = Set(KeyboardShortcutModifier.allCases.filter { event.modifierFlags.contains($0.eventModifier) })
        let stroke = KeyboardShortcut(key: key, modifiers: modifiers)
        setStrokes(strokes == [ShortcutCommand.chordPrefix] ? strokes + [stroke] : [stroke])
    }
}
