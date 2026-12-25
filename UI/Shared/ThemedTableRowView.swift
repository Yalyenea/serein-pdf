import AppKit

final class ThemedTableRowView: NSTableRowView {
    var selectionCornerRadius: CGFloat = 0
    var selectionInsets: NSSize = .zero

    private var hovered = false { didSet { needsDisplay = true } }

    func enableHover() {
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard hovered, !isSelected else { return }
        NightModeStyle.primaryTextColor.withAlphaComponent(0.06).setFill()
        selectionPath.fill()
    }

    private var selectionPath: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: selectionInsets.width, dy: selectionInsets.height),
                     xRadius: selectionCornerRadius, yRadius: selectionCornerRadius)
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NightModeStyle.selectedChromeBackgroundColor.setFill()
        selectionPath.fill()
    }
}
