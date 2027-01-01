import AppKit

extension NSImage {
    static func colorDot(_ color: NSColor, size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let disk = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            color.withAlphaComponent(1).setFill()
            disk.fill()
            NSColor.gray.withAlphaComponent(0.4).setStroke()
            disk.lineWidth = 0.6
            disk.stroke()
            return true
        }
    }
}

extension AppConfiguration {
    @MainActor
    func highlightColorItem(for color: HighlightColor, appearance: NSAppearance, target: AnyObject,
                            action: Selector, context: Any) -> NSMenuItem {
        let menu = highlightColorMenu(for: color, appearance: appearance, target: target, action: action, context: context)
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "").bind(.chooseHighlightColor)
        item.submenu = menu
        return item
    }

    @MainActor
    func highlightColorMenu(for color: HighlightColor, appearance: NSAppearance, target: AnyObject,
                            action: Selector, context: Any) -> NSMenu {
        let menu = NSMenu(title: L10n.text("Color", "颜色"))
        menu.autoenablesItems = false
        let checked = annotations.highlights.index(of: color)
        for (index, ink) in annotations.highlights.colors.enumerated() {
            let option = menu.addItem(withTitle: ink.menuTitle, action: action, keyEquivalent: "")
            option.bind(ShortcutCommand.highlightColors[index])
            option.target = target
            option.tag = index
            option.representedObject = context
            option.image = .colorDot(NightModeStyle.highlightColor(for: ink, appearance: appearance), size: 16)
            option.state = index == checked ? .on : .off
        }
        arrange(menu, for: .colorMenu)
        return menu
    }
}

/// Shared by the selection tools and the saved colors in Settings.
final class HighlightSwatches: NSView {
    static let spacing: CGFloat = 26
    private let buttons = HighlightColor.presets.indices.map { Swatch(index: $0) }
    var onSelect: ((Int) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for button in buttons {
            button.target = self
            button.action = #selector(selectColor(_:))
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(buttons.count) * Self.spacing, height: 26)
    }

    func display(_ colors: [HighlightColor], selected: Int?) {
        for (button, color) in zip(buttons, colors) {
            button.color = color
            button.state = button.tag == selected ? .on : .off
            button.setAccessibilityValue(button.state == .on)
            button.setAccessibilityLabel(color.menuTitle)
            button.toolTip = "\(button.tag + 1)  ·  \(color.menuTitle)"
            button.needsDisplay = true
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width / CGFloat(buttons.count)
        for button in buttons {
            button.frame = NSRect(x: CGFloat(button.tag) * width, y: 0, width: width, height: bounds.height)
        }
    }

    @objc private func selectColor(_ sender: NSButton) { onSelect?(sender.tag) }

    private final class Swatch: NSButton {
        var color: HighlightColor = .default
        private var hovered = false

        init(index: Int) {
            super.init(frame: .zero)
            tag = index
            title = ""
            identifier = .init("highlightSwatch\(index + 1)")
            isBordered = false
            setButtonType(.momentaryChange)
            setAccessibilityRole(.radioButton)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
        override func viewDidHide() { super.viewDidHide(); hovered = false }

        override func draw(_ dirtyRect: NSRect) {
            let diameter = min(min(bounds.width, bounds.height) - 7, isHighlighted ? 14 : hovered ? 18 : 16)
            let circle = NSRect(x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2, width: diameter, height: diameter)
            let path = NSBezierPath(ovalIn: circle)
            let ink = NightModeStyle.highlightColor(for: color, appearance: effectiveAppearance).withAlphaComponent(1)
            ink.setFill()
            path.fill()
            let foreground = NightModeStyle.primaryTextColor
            foreground.withAlphaComponent(0.17).setStroke()
            path.lineWidth = 0.65
            path.stroke()
            if state == .on {
                foreground.withAlphaComponent(0.85).setStroke()
                let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -2.4, dy: -2.4))
                ring.lineWidth = 1.4
                ring.stroke()
            }
        }
    }
}
