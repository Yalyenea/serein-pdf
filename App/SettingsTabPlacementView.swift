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
            button.constrainPreviewAspectRatio()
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
    private static let previewInset: CGFloat = 12
    private static let captionHeight: CGFloat = 40
    private static let previewHeightRatio: CGFloat = 2.0 / 3.0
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

    func constrainPreviewAspectRatio() {
        // Reserve a fixed caption and keep the miniature reader at 3:2 across window sizes.
        let ratio = Self.previewHeightRatio
        let extra = Self.captionHeight + Self.previewInset - 2 * Self.previewInset * ratio
        heightAnchor.constraint(equalTo: widthAnchor, multiplier: ratio, constant: extra).isActive = true
    }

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
            let divider = NightModeStyle.chromeDividerColor
            let card = NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 8, yRadius: 8)
            let engaged = isEnabled && (isHighlighted || isHovered)
            let fillOpacity = selected ? TabChrome.selectionOpacity : engaged ? TabChrome.hoverOpacity : 0
            selection.withAlphaComponent(fillOpacity).setFill()
            card.fill()
            (selected ? primary.withAlphaComponent(0.68) : NightModeStyle.chromeStrokeColor).setStroke()
            card.lineWidth = selected ? 1.25 : 0.75
            card.stroke()

            drawPreview(in: preview, ink: primary, selection: selection, divider: divider)

            let label = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: selected ? .semibold : .medium),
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

    private func drawPreview(in frame: NSRect, ink: NSColor, selection: NSColor, divider: NSColor) {
        let window = NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5)
        NightModeStyle.readerBackdropColor.setFill()
        window.fill()

        NSGraphicsContext.saveGraphicsState()
        window.addClip()
        let isVertical = mode == .verticalSidebar
        let titlebarHeight = (frame.height * 0.13).rounded()
        let contentTop = frame.minY + (isVertical ? 0 : titlebarHeight)
        let documentSidebarWidth = isVertical ? (frame.width * 0.23).rounded() : 0
        let outlineWidth = max(66, (frame.width * 0.22).rounded())
        let outlineX = frame.maxX - outlineWidth
        let titlebarCenterY = (frame.minY + titlebarHeight / 2).rounded()
        let entry = NSRect(x: frame.minX + 33, y: titlebarCenterY - 4, width: 11, height: 8)

        if isVertical {
            let x = frame.minX
            let separatorX = x + documentSidebarWidth
            divider.setFill()
            NSBezierPath.fill(NSRect(x: separatorX, y: frame.minY, width: 1, height: frame.height))
            for index in 0..<3 {
                let tabHeight = (frame.height * 0.09).rounded()
                let tab = NSRect(x: x + 5, y: frame.minY + titlebarHeight + CGFloat(index) * (tabHeight + 3),
                                 width: documentSidebarWidth - 10, height: tabHeight)
                drawMiniTab(tab, active: index == 0, vertical: true, ink: ink, selection: selection)
            }
        } else {
            if paneStyle == .compact && !usesGlass {
                ThemeManager.shared.snapshot.dynamicColor(for: .titlebarSurface).setFill()
                NSBezierPath.fill(NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: titlebarHeight))
            }

            let tabsX = entry.minX
            let width = min((frame.width * 0.20).rounded(), floor((outlineX - tabsX - 14) / 3))
            for index in 0..<3 {
                let tab = NSRect(x: tabsX + CGFloat(index) * (width + 4), y: frame.minY,
                                 width: width, height: titlebarHeight)
                drawMiniTab(tab, active: index == 0, vertical: false, ink: ink, selection: NightModeStyle.readerBackdropColor)
            }
        }

        divider.setFill()
        NSBezierPath.fill(NSRect(x: outlineX, y: contentTop, width: 1, height: frame.maxY - contentTop))
        if isVertical { drawSidebarEntry(in: entry, ink: ink) }
        let rightEntry = NSRect(x: frame.maxX - 16, y: entry.minY, width: entry.width, height: entry.height)
        drawSidebarEntry(in: rightEntry, trailing: true, ink: ink)
        let modeCenterY = titlebarCenterY
        let modesWidth = rightEntry.minX - outlineX
        SettingsOutlinePreview.drawModes(center: NSPoint(x: outlineX + modesWidth / 2, y: modeCenterY),
                                         width: modesWidth, ink: ink)
        // Muted traffic lights and outline lines give the document tabs visual priority.
        ink.withAlphaComponent(0.28).setFill()
        for index in 0..<3 {
            let dot = NSRect(x: frame.minX + 8 + CGFloat(index) * 7, y: titlebarCenterY - 2, width: 4, height: 4)
            NSBezierPath(ovalIn: dot).fill()
        }
        for (index, length) in [22.0, 17.0, 20.0].enumerated() {
            NSBezierPath.fill(NSRect(x: outlineX + 8, y: modeCenterY + 11 + CGFloat(index) * 6,
                                     width: length, height: 1))
        }

        let leftInset = documentSidebarWidth
        let rightInset = outlineWidth
        if paneStyle == .comfortable {
            let area = NSRect(x: frame.minX + leftInset, y: contentTop,
                              width: frame.width - leftInset - rightInset, height: frame.maxY - contentTop)
            NightModeStyle.readerBackdropColor.setFill()
            area.fill()
            let panel = NSBezierPath(roundedRect: area.insetBy(dx: 3, dy: 3), xRadius: 3, yRadius: 3)
            ink.withAlphaComponent(0.15).setStroke()
            panel.stroke()
        }
        let margin = (frame.height * 0.07).rounded()
        let pageHeight = frame.maxY - contentTop - 2 * margin
        let pageWidth = (pageHeight * 0.74).rounded()
        let pageX = (frame.midX + (leftInset - rightInset - pageWidth) / 2).rounded()
        let page = NSRect(x: pageX, y: contentTop + margin, width: pageWidth, height: pageHeight)
        drawPage(in: page, divider: divider)
        NSGraphicsContext.restoreGraphicsState()

        divider.setStroke()
        window.lineWidth = 1
        window.stroke()
    }

    private func drawSidebarEntry(in frame: NSRect, trailing: Bool = false, ink: NSColor) {
        ink.withAlphaComponent(0.55).setStroke()
        let outline = NSBezierPath(roundedRect: frame, xRadius: 1.5, yRadius: 1.5)
        let x = trailing ? frame.maxX - 3.5 : frame.minX + 3.5
        outline.move(to: NSPoint(x: x, y: frame.minY))
        outline.line(to: NSPoint(x: x, y: frame.maxY))
        outline.lineWidth = 0.75
        outline.stroke()
    }

    private func drawPage(in frame: NSRect, divider: NSColor) {
        NightModeStyle.pageBackgroundColor.setFill()
        NSBezierPath.fill(frame)
        divider.setStroke()
        NSBezierPath.stroke(frame)
        let ink = NightModeStyle.pageForegroundColor
        let text = frame.insetBy(dx: frame.width * 0.14, dy: frame.height * 0.16)
        ink.withAlphaComponent(0.62).setFill()
        NSBezierPath.fill(NSRect(x: text.minX, y: text.minY, width: text.width * 0.68, height: 3))
        ink.withAlphaComponent(0.38).setFill()
        for (index, fraction) in [1.0, 0.95, 0.83, 0.58, 1.0, 0.89, 0.65].enumerated() {
            let line = CGFloat(index) + (index < 4 ? 1.5 : 2.2)
            NSBezierPath.fill(NSRect(x: text.minX, y: text.minY + line * text.height / 11,
                                     width: text.width * fraction, height: 1.25))
        }
    }

    private func drawMiniTab(_ frame: NSRect, active: Bool, vertical: Bool, ink: NSColor, selection: NSColor) {
        let glass = usesGlass && active
        let selected = glass ? ink.withAlphaComponent(0.09) : selection
        let background = active ? selected : (vertical ? ink.withAlphaComponent(0.12) : .clear)
        background.setFill()
        if vertical || glass {
            let visible = glass ? frame.insetBy(dx: 0, dy: 1) : frame
            NSBezierPath(roundedRect: visible, xRadius: 3, yRadius: 3).fill()
        } else {
            frame.fill()
        }

        if active && !glass {
            ink.withAlphaComponent(TabChrome.ruleOpacity).setFill()
            let rule = vertical
                ? NSRect(x: frame.minX + 1, y: frame.minY + 2, width: 1, height: frame.height - 4)
                : NSRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1)
            NSBezierPath.fill(rule)
        }
        ink.withAlphaComponent(active ? 0.72 : 0.52).setFill()
        NSBezierPath.fill(NSRect(x: frame.minX + 6, y: frame.midY - 1, width: frame.width * 0.57, height: 1.5))
    }
}

@MainActor
enum SettingsOutlinePreview {
    static func drawModes(center: NSPoint, width: CGFloat, ink: NSColor) {
        let symbols = RightSidebarMode.allCases.map(\.symbol)
        let segmentWidth = min(14, floor((width - 8) / CGFloat(symbols.count)))
        let start = center.x - segmentWidth * CGFloat(symbols.count) / 2
        for (index, symbol) in symbols.enumerated() {
            let segment = NSRect(x: start + CGFloat(index) * segmentWidth, y: center.y - 5, width: segmentWidth, height: 10)
            if index == 0 {
                ink.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: segment, xRadius: 2, yRadius: 2).fill()
            }
            let tint = ink.withAlphaComponent(index == 0 ? 0.78 : 0.5)
            let configuration = NSImage.SymbolConfiguration(pointSize: 7, weight: .medium)
                .applying(.init(paletteColors: [tint]))
            guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { continue }
            let glyph = NSRect(x: segment.midX - icon.size.width / 2, y: center.y - icon.size.height / 2,
                               width: icon.size.width, height: icon.size.height)
            icon.draw(in: glyph, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
