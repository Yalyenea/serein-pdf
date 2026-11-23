import AppKit

/// AppKit still handles menu tracking, type-to-select and accessibility.
final class SettingsPopUpButton: NSPopUpButton {
    private static let valueFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let textLeadingInset: CGFloat = 5
    private static let textTrailingInset: CGFloat = 23
    private let label = NSTextFieldCell(textCell: "")
    private var valueColor = NSColor.labelColor
    private var arrowColor = NSColor.secondaryLabelColor
    private var hoverColor = NSColor.clear
    private var hoverTextColor = NSColor.labelColor
    private var hovered = false

    init(valueAlignment: NSTextAlignment = .right) {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        (cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        label.font = Self.valueFont
        label.alignment = valueAlignment
        label.lineBreakMode = .byTruncatingTail
        label.wraps = false
        focusRingType = .none
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var alignmentRectInsets: NSEdgeInsets { .init() }

    override var intrinsicContentSize: NSSize {
        // Size the whole menu once per layout so choosing a shorter value never moves the arrow.
        let textWidth = itemTitles.reduce(CGFloat.zero) { width, title in
            max(width, (title as NSString).size(withAttributes: [.font: Self.valueFont]).width)
        }
        // NSTextFieldCell has two points of drawing inset at each end of its text frame.
        let fittingWidth = Self.textLeadingInset + textWidth + 4 + Self.textTrailingInset
        return NSSize(width: max(96, ceil(fittingWidth / 16) * 16), height: 30)
    }

    override func synchronizeTitleAndSelectedItem() {
        super.synchronizeTitleAndSelectedItem()
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    func applyTheme(text: NSColor, arrow: NSColor, hover: NSColor, hoverText: NSColor) {
        valueColor = text
        arrowColor = arrow
        hoverColor = hover
        hoverTextColor = hoverText
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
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
        let focused = window?.firstResponder === self && window?.isKeyWindow == true
        let active = isEnabled && (hovered || focused || cell?.isHighlighted == true)
        if active {
            hoverColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        if focused {
            hoverTextColor.withAlphaComponent(0.7).setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 5, yRadius: 5)
            outline.lineWidth = 1.5
            outline.stroke()
        }

        let labelColor = active ? hoverTextColor : valueColor
        label.stringValue = titleOfSelectedItem ?? ""
        label.textColor = isEnabled ? labelColor : arrowColor
        let textHeight = ceil(label.cellSize.height)
        let titleFrame = NSRect(x: Self.textLeadingInset, y: floor(bounds.midY - textHeight / 2),
                                width: max(0, bounds.width - Self.textLeadingInset - Self.textTrailingInset), height: textHeight)
        label.drawInterior(withFrame: titleFrame, in: self)

        let x = bounds.maxX - 12
        let y = bounds.midY
        let down: CGFloat = isFlipped ? 1 : -1
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: x - 3.5, y: y - down * 1.5))
        chevron.line(to: NSPoint(x: x, y: y + down * 2))
        chevron.line(to: NSPoint(x: x + 3.5, y: y - down * 1.5))
        chevron.lineWidth = 1.35
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        (active ? hoverTextColor : arrowColor).setStroke()
        chevron.stroke()
    }

}
