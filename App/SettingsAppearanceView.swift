import AppKit

final class SettingsAppearanceView: NSView {
    private let lightPreview = SettingsReaderPreview(appearanceName: .aqua)
    private let darkPreview = SettingsReaderPreview(appearanceName: .darkAqua)

    init(mode: NSPopUpButton, lightPreset: NSPopUpButton, darkPreset: NSPopUpButton,
         lightColors: NSView, darkColors: NSView) {
        super.init(frame: .zero)
        let modeRow = SettingsForm.row(L10n.text("Mode", "模式"), mode)
        modeRow.identifier = .init("settingsGroupSurface")

        let light = column(title: L10n.text("Light Theme", "浅色主题"), preview: lightPreview,
                           preset: lightPreset, colors: lightColors)
        let dark = column(title: L10n.text("Dark Theme", "深色主题"), preview: darkPreview,
                          preset: darkPreset, colors: darkColors)
        let columns = NSStackView(views: [light, dark])
        columns.spacing = 16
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
            columns.topAnchor.constraint(equalTo: modeRow.bottomAnchor, constant: 18),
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

    func updateLayout(_ layout: AppConfiguration.Layout, mode: TabPresentationMode) {
        let illustration = SettingsReaderIllustration(mode: mode, paneStyle: layout.paneStyle, usesGlass: layout.usesGlass)
        lightPreview.illustration = illustration
        darkPreview.illustration = illustration
    }

    private func column(title: String, preview: SettingsReaderPreview, preset: NSPopUpButton, colors: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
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
    override var isFlipped: Bool { true }
    var illustration = SettingsReaderIllustration(mode: .verticalSidebar, paneStyle: .compact, usesGlass: false) {
        didSet { if illustration != oldValue { needsDisplay = true } }
    }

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
        previewAppearance.performAsCurrentDrawingAppearance {
            illustration.draw(in: windowRect, theme: descriptor, appearance: previewAppearance, sampleText: true)
        }
        if interactionOpacity > 0 {
            let border = NSBezierPath(roundedRect: windowRect, xRadius: 6, yRadius: 6)
            descriptor.color(for: .primaryText, appearance: previewAppearance)
                .withAlphaComponent(interactionOpacity * 4).setStroke()
            border.lineWidth = 1.5
            border.stroke()
        }
    }
}
