import AppKit

final class SettingsAppearanceView: NSView {
    private let lightPreview = SettingsReaderPreview(appearanceName: .aqua)
    private let darkPreview = SettingsReaderPreview(appearanceName: .darkAqua)

    init(mode: NSPopUpButton, lightPreset: NSPopUpButton, darkPreset: NSPopUpButton,
         lightColors: NSView, darkColors: NSView) {
        super.init(frame: .zero)
        let modeRow = makeModeRow(mode)

        let light = column(title: L10n.text("Light Theme", "浅色主题"), preview: lightPreview,
                           preset: lightPreset, colors: lightColors)
        let dark = column(title: L10n.text("Dark Theme", "深色主题"), preview: darkPreview,
                          preset: darkPreset, colors: darkColors)
        let columns = NSStackView(views: [light, dark])
        columns.spacing = 22
        columns.distribution = .fillEqually
        columns.alignment = .top
        for component in [modeRow, columns] {
            component.translatesAutoresizingMaskIntoConstraints = false
            addSubview(component)
        }
        NSLayoutConstraint.activate([
            modeRow.topAnchor.constraint(equalTo: topAnchor),
            modeRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            modeRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.topAnchor.constraint(equalTo: modeRow.bottomAnchor, constant: 22),
            columns.leadingAnchor.constraint(equalTo: leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.bottomAnchor.constraint(equalTo: bottomAnchor),
            lightPreset.widthAnchor.constraint(equalTo: darkPreset.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(snapshot: ThemeSnapshot) {
        lightPreview.descriptor = snapshot.light
        darkPreview.descriptor = snapshot.dark
    }

    private func column(title: String, preview: SettingsReaderPreview, preset: NSPopUpButton, colors: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.setAccessibilityElement(false) // The native popup already exposes the same label.
        preset.setAccessibilityLabel(title)

        let heading = SettingsThemeMenuTarget(frame: .zero)
        let style = preview === lightPreview ? "light" : "dark"
        heading.identifier = .init("themeHeading.\(style)")
        preview.identifier = .init("themePreview.\(style)")
        heading.preset = preset
        preview.preset = preset
        pin(label, in: heading)
        // Align the preset's first glyph with the heading while letting the preview grow independently.
        let selection = NSStackView(views: [preset, NSView()])
        selection.edgeInsets.left = SettingsFormMetrics.horizontalInset - SettingsPopUpButton.textLeadingInset
        let palette = insetRow(colors)
        let divider = NSView()
        divider.identifier = .init("settingsRowDivider")
        let stack = NSStackView(views: [heading, preview, selection, divider, palette])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(4, after: selection)
        for row in stack.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 2.0 / 3.0).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return stack
    }

    private func makeModeRow(_ selector: NSPopUpButton) -> NSView {
        let row = NSView()
        row.identifier = .init("settingsGroupSurface")
        let label = NSTextField(labelWithString: L10n.text("Mode", "模式"))
        label.font = .systemFont(ofSize: 14)
        label.translatesAutoresizingMaskIntoConstraints = false
        selector.translatesAutoresizingMaskIntoConstraints = false
        selector.setAccessibilityLabel(label.stringValue)
        row.addSubview(label)
        row.addSubview(selector)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 48),
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: selector.leadingAnchor, constant: -10),
            selector.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -SettingsFormMetrics.horizontalInset),
            selector.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func insetRow(_ content: NSView) -> NSView {
        let row = NSView()
        pin(content, in: row)
        return row
    }

    private func pin(_ content: NSView, in row: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -SettingsFormMetrics.horizontalInset),
            content.topAnchor.constraint(equalTo: row.topAnchor),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
    }
}

private class SettingsThemeMenuTarget: NSView {
    weak var preset: NSPopUpButton?
    private var hovered = false
    private var trackingClick = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var mouseDownCanMoveWindow: Bool { false }

    var interactionOpacity: CGFloat {
        guard hovered, preset?.isEnabled == true else { return 0 }
        return trackingClick ? 0.14 : 0.07
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Both the title text and the surrounding space open the same popup.
        super.hitTest(point).map { _ in self }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func mouseDown(with event: NSEvent) {
        guard preset?.isEnabled == true else { return }
        trackingClick = true
        setHovered(true)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        setHovered(bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func mouseUp(with event: NSEvent) {
        let activate = trackingClick && bounds.contains(convert(event.locationInWindow, from: nil))
        trackingClick = false
        needsDisplay = true
        guard activate, let preset, preset.isEnabled else { return }
        // Dispatch through the control so AppKit opens and tracks the native menu.
        window?.makeFirstResponder(preset)
        preset.performClick(nil)
        if let window {
            setHovered(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard interactionOpacity > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            NightModeStyle.primaryTextColor.withAlphaComponent(interactionOpacity).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
    }

    private func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        needsDisplay = true
    }
}

private final class SettingsReaderPreview: SettingsThemeMenuTarget {
    private static let serif = NSFont.systemFont(ofSize: 24).fontDescriptor.withDesign(.serif)!

    private let previewAppearance: NSAppearance
    var descriptor: ThemeDescriptor {
        didSet { if descriptor != oldValue { needsDisplay = true } }
    }

    init(appearanceName: NSAppearance.Name) {
        let previewAppearance = NSAppearance(named: appearanceName)!
        self.previewAppearance = previewAppearance
        descriptor = ThemeRegistry.snapshot(for: .default).descriptor(for: previewAppearance)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layerContentsRedrawPolicy = .duringViewResize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let windowRect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let windowPath = NSBezierPath(roundedRect: windowRect, xRadius: 7, yRadius: 7)
        let sidebarWidth = (bounds.width * 0.25).rounded()
        let outlineWidth = (bounds.width * 0.18).rounded()
        let outlineX = bounds.maxX - outlineWidth
        let pageInset = (bounds.height * 0.078).rounded()
        let pageHeight = bounds.height - 2 * pageInset
        let pageWidth = (pageHeight * 0.74).rounded()
        let pageX = (bounds.midX + (sidebarWidth - outlineWidth - pageWidth) / 2).rounded()
        let pageRect = NSRect(x: pageX, y: bounds.minY + pageInset, width: pageWidth, height: pageHeight)

        let descriptor = self.descriptor
        let previewAppearance = self.previewAppearance
        previewAppearance.performAsCurrentDrawingAppearance {
            func color(_ role: ThemeColorRole) -> NSColor {
                descriptor.color(for: role, appearance: previewAppearance)
            }
            let divider = color(.chromeDivider)
            color(.readerBackdrop).setFill()
            windowPath.fill()
            divider.setFill()
            NSRect(x: sidebarWidth, y: windowRect.minY, width: 1, height: windowRect.height).fill()
            NSRect(x: outlineX, y: windowRect.minY, width: 1, height: windowRect.height).fill()
            let tab = NSRect(x: 6, y: bounds.maxY - 34, width: sidebarWidth - 12, height: 20)
            color(.selectedChromeBackground).withAlphaComponent(TabChrome.selectionOpacity).setFill()
            NSBezierPath(roundedRect: tab, xRadius: 4, yRadius: 4).fill()
            color(.secondaryText).withAlphaComponent(TabChrome.ruleOpacity).setFill()
            NSBezierPath.fill(NSRect(x: tab.minX + 1, y: tab.minY + 4, width: 1, height: tab.height - 8))

            let filename = NSAttributedString(string: "Serein.pdf", attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .medium),
                .foregroundColor: color(.primaryText),
            ])
            filename.draw(at: NSPoint(x: tab.minX + 6, y: tab.midY - filename.size().height / 2))

            let modeCenter = NSPoint(x: outlineX + outlineWidth / 2, y: windowRect.maxY - 11)
            SettingsOutlinePreview.drawModes(center: modeCenter, width: outlineWidth,
                                             ink: color(.primaryText))
            color(.secondaryText).withAlphaComponent(0.4).setFill()
            for (index, fraction) in [0.65, 0.49, 0.58].enumerated() {
                NSBezierPath.fill(NSRect(x: outlineX + 8, y: modeCenter.y - 14 - CGFloat(index) * 7,
                                         width: (outlineWidth - 16) * fraction, height: 1))
            }

            let pagePath = NSBezierPath(rect: pageRect)
            color(.pageBackground).setFill()
            pagePath.fill()
            divider.setStroke()
            pagePath.lineWidth = 1
            pagePath.stroke()

            // The light PDF filter tints the paper and leaves black text black.
            let ink: NSColor = switch descriptor.pdfStyle {
            case .none, .paper: .black
            case .darkPaper: color(.pageForeground)
            }
            drawSample(in: pageRect, ink: ink)
        }

        let active = interactionOpacity > 0
        (active ? previewAppearance : effectiveAppearance).performAsCurrentDrawingAppearance {
            let border = active ? descriptor.color(for: .primaryText, appearance: previewAppearance)
                .withAlphaComponent(interactionOpacity * 4)
                : SettingsChrome.dividerColor
            border.setStroke()
            windowPath.lineWidth = active ? 1.5 : 1
            windowPath.stroke()
        }
    }

    private func drawSample(in page: NSRect, ink: NSColor) {
        let scale = page.height / 152
        let margin = 13 * scale
        let title = NSAttributedString(string: "Serein", attributes: [
            .font: NSFont(descriptor: Self.serif, size: 24 * scale)!,
            .foregroundColor: ink,
        ])
        let titleOrigin = NSPoint(x: page.minX + margin, y: page.maxY - 19 * scale - title.size().height)
        title.draw(at: titleOrigin)

        let body = NSAttributedString(string: L10n.text(
            "Morning light fell across the desk. A breeze stirred the curtain.\n\nShe turned the page.",
            "晨光斜照书桌，微风拂动窗帘。\n\n她翻过一页。"
        ), attributes: [.font: NSFont(descriptor: Self.serif, size: 9 * scale)!, .foregroundColor: ink])
        let bodyTop = titleOrigin.y - 14 * scale
        let bodyRect = NSRect(x: titleOrigin.x, y: page.minY + margin,
                              width: page.width - 2 * margin, height: bodyTop - page.minY - margin)
        body.draw(with: bodyRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }
}
