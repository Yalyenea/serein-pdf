import AppKit

final class SettingsTabPlacementView: NSStackView {
    private let sidebar = SettingsTabPlacementButton(mode: .verticalSidebar, title: L10n.text("Sidebar Tabs", "侧栏标签"))
    private let titlebar = SettingsTabPlacementButton(mode: .horizontalTitlebar, title: L10n.text("Titlebar Tabs", "顶栏标签"))

    func updatePreview(_ layout: AppConfiguration.Layout) {
        for button in [sidebar, titlebar] {
            button.paneStyle = layout.paneStyle
            button.usesGlass = layout.usesGlass
        }
        refreshChromeColors()
    }
    var onSelect: ((TabPresentationMode) -> Void)?

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        distribution = .fillEqually
        alignment = .top
        spacing = 12
        for button in [sidebar, titlebar] {
            addArrangedSubview(button)
            button.target = self
            button.action = #selector(selectPlacement(_:))
            button.heightAnchor.constraint(equalToConstant: 150).isActive = true
        }
        update(mode: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(mode: TabPresentationMode?) {
        for button in [sidebar, titlebar] {
            button.isEnabled = mode != nil
            button.state = button.mode == mode ? .on : .off
            button.toolTip = mode == nil ? L10n.text("Open a reader window to change its tabs.", "打开阅读窗口后可设置标签位置。") : nil
        }
        refreshChromeColors()
    }

    func refreshChromeColors() {
        sidebar.needsDisplay = true
        titlebar.needsDisplay = true
    }

    @objc private func selectPlacement(_ button: SettingsTabPlacementButton) {
        onSelect?(button.mode)
    }
}

private final class PlacementCardCell: NSButtonCell {
    override func hitTest(for event: NSEvent, in cellFrame: NSRect, of controlView: NSView) -> NSCell.HitResult {
        // A standard radio cell only tracks its dot and title. The entire drawn card is the control.
        let point = controlView.convert(event.locationInWindow, from: nil)
        return cellFrame.contains(point) ? [.contentArea, .trackableArea] : []
    }
}

private final class SettingsTabPlacementButton: NSButton {
    private static let previewInset: CGFloat = 9
    private static let captionHeight: CGFloat = 32
    let mode: TabPresentationMode
    var paneStyle: AppConfiguration.PaneStyle = .compact
    var usesGlass = false
    private var isHovered = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var alignmentRectInsets: NSEdgeInsets { .init() }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 1, dy: 1) }

    init(mode: TabPresentationMode, title: String) {
        self.mode = mode
        super.init(frame: .zero)
        cell = PlacementCardCell(textCell: title)
        self.title = title
        identifier = NSUserInterfaceItemIdentifier("settingsTabs.\(mode.rawValue)")
        setAccessibilityLabel(title)
        // Keep AppKit's radio state, key handling and accessibility with a custom preview.
        setButtonType(.radio)
        isBordered = false
        focusRingType = .exterior
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 8, yRadius: 8).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = Self.previewInset
        let preview = NSRect(x: inset, y: inset, width: bounds.width - 2 * inset,
                             height: bounds.height - inset - Self.captionHeight)
        guard preview.width >= 170, preview.height >= 64 else { return }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let selected = state == .on
            let primary = NightModeStyle.primaryTextColor
            let secondary = NightModeStyle.secondaryTextColor
            let selection = NightModeStyle.selectedChromeBackgroundColor
            let card = NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 8, yRadius: 8)
            let engaged = isEnabled && (isHighlighted || isHovered)
            let fillOpacity = selected ? TabChrome.selectionOpacity : engaged ? TabChrome.hoverOpacity : 0
            selection.withAlphaComponent(fillOpacity).setFill()
            card.fill()
            (selected ? primary.withAlphaComponent(0.68) : NightModeStyle.chromeStrokeColor).setStroke()
            card.lineWidth = selected ? 1.25 : 0.75
            card.stroke()

            SettingsReaderIllustration(mode: mode, paneStyle: paneStyle, usesGlass: usesGlass)
                .draw(in: preview, theme: ThemeManager.shared.snapshot.descriptor(for: effectiveAppearance),
                      appearance: effectiveAppearance, sampleText: false)

            let label = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium),
                .foregroundColor: isEnabled ? primary : secondary,
            ])
            let labelCenterY = preview.maxY + (bounds.maxY - preview.maxY) / 2
            label.draw(at: NSPoint(x: preview.minX, y: labelCenterY - label.size().height / 2))

            if selected {
                // The check remains distinct from the keyboard focus ring in every theme.
                let check = NSBezierPath()
                let x = preview.maxX - 13
                check.move(to: NSPoint(x: x, y: labelCenterY))
                check.line(to: NSPoint(x: x + 3.5, y: labelCenterY + 3.5))
                check.line(to: NSPoint(x: x + 10, y: labelCenterY - 3.5))
                check.lineWidth = 1.6
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                primary.setStroke()
                check.stroke()
            }
        }
    }
}
