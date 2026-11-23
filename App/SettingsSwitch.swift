import AppKit

final class SettingsSwitch: NSControl {
    private var onTrack = NSColor.controlAccentColor
    private var offTrack = NSColor.controlBackgroundColor
    private var border = NSColor.separatorColor
    private var onThumb = NSColor.white
    private var offThumb = NSColor.secondaryLabelColor
    private var focus = NSColor.keyboardFocusIndicatorColor

    override var intrinsicContentSize: NSSize { NSSize(width: 40, height: 26) }
    override var acceptsFirstResponder: Bool { isEnabled }

    var state: NSControl.StateValue = .off {
        didSet {
            guard state != oldValue else { return }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    override var isEnabled: Bool {
        didSet { if isEnabled != oldValue { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        focusRingType = .none
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilitySubrole(.switch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTheme(onTrack: NSColor, offTrack: NSColor, border: NSColor,
                    onThumb: NSColor, offThumb: NSColor, focus: NSColor) {
        self.onTrack = onTrack
        self.offTrack = offTrack
        self.border = border
        self.onThumb = onThumb
        self.offThumb = offThumb
        self.focus = focus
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

    @discardableResult
    func activate() -> Bool {
        guard isEnabled else { return false }
        state = state == .on ? .off : .on
        sendAction(action, to: target)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " ",
              event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        if !event.isARepeat { activate() }
    }

    override func accessibilityValue() -> Any? { NSNumber(value: state == .on) }

    override func accessibilityPerformPress() -> Bool { activate() }

    override func draw(_ dirtyRect: NSRect) {
        let isOn = state == .on
        let isFocused = window?.firstResponder === self && window?.isKeyWindow == true
        let track = NSRect(x: bounds.maxX - 37, y: floor(bounds.midY - 10), width: 36, height: 20)
        let lineWidth: CGFloat = isFocused ? 1.75 : 1
        let outline = track.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let radius = outline.height / 2
        let path = NSBezierPath(roundedRect: outline, xRadius: radius, yRadius: radius)
        func visible(_ color: NSColor) -> NSColor {
            isEnabled ? color : color.withAlphaComponent(color.alphaComponent * 0.5)
        }
        visible(isOn ? onTrack : offTrack).setFill()
        path.fill()
        visible(isFocused ? focus : border).setStroke()
        path.lineWidth = lineWidth
        path.stroke()

        // Position still communicates state when color differentiation is disabled.
        let thumbOnRight = isOn != (userInterfaceLayoutDirection == .rightToLeft)
        let thumb = NSRect(x: thumbOnRight ? track.maxX - 17 : track.minX + 3,
                           y: track.minY + 3, width: 14, height: 14)
        visible(isOn ? onThumb : offThumb).setFill()
        NSBezierPath(ovalIn: thumb).fill()
    }
}
