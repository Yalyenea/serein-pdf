import AppKit

/// The same compact hit area for icon and text actions in reader popovers.
final class ReaderCardButton: NSButton {
    private var hovered = false { didSet { needsDisplay = true } }
    var emphasized = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        isBordered = false
        imageHugsTitle = true
        bezelStyle = .regularSquare
        focusRingType = .none
        font = .systemFont(ofSize: 12, weight: .medium)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var alignmentRectInsets: NSEdgeInsets { .init() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: title.isEmpty ? 26 : super.intrinsicContentSize.width + 12, height: 26)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidHide() { super.viewDidHide(); hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled, emphasized || hovered || isHighlighted || window?.firstResponder === self {
            let ink = contentTintColor ?? NightModeStyle.primaryTextColor
            let opacity: CGFloat = isHighlighted ? 0.20 : hovered ? 0.14 : 0.09
            ink.withAlphaComponent(opacity).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        super.draw(dirtyRect)
    }
}
