import AppKit

enum SettingsFormMetrics {
    static let horizontalInset: CGFloat = 14
    static let rowHeight: CGFloat = 40
    static let panelRowHeight: CGFloat = 35
    static let valueInset: CGFloat = 8
    static let valueWidth: CGFloat = 210
}

final class SettingsContentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SettingsSwitchHitArea: NSButton {
    private weak var toggle: SettingsSwitch?

    init(toggle: SettingsSwitch) {
        self.toggle = toggle
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        refusesFirstResponder = true
        setAccessibilityHidden(true)
        target = self
        action = #selector(toggleSetting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggleSetting() {
        guard let toggle, toggle.isEnabled else { return }
        toggle.window?.makeFirstResponder(toggle)
        toggle.activate()
    }
}

@MainActor
enum SettingsForm {
    static func row(_ title: String, _ control: NSView, detail: NSTextField? = nil,
                    minHeight: CGFloat = SettingsFormMetrics.rowHeight) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let labelArea: NSView
        if let detail {
            let labels = NSStackView(views: [label, detail])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            labelArea = labels
        } else {
            labelArea = label
        }
        labelArea.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(labelArea)
        row.addSubview(control)

        let isSwitch = control is SettingsSwitch
        if let selector = control as? SettingsPopUpButton, selector.accessibilityLabel() == nil {
            selector.setAccessibilityLabel(title)
        }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
            labelArea.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            labelArea.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor,
                                                 constant: -SettingsFormMetrics.horizontalInset),
            labelArea.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labelArea.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 5),
            labelArea.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -5),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor,
                                               constant: -SettingsFormMetrics.horizontalInset - (isSwitch ? SettingsFormMetrics.valueInset : 0)),
        ])
        if let toggle = control as? SettingsSwitch {
            label.setAccessibilityHidden(true)
            let hitArea = SettingsSwitchHitArea(toggle: toggle)
            hitArea.toolTip = toggle.toolTip
            // The transparent button tracks mouse presses anywhere in the row; the switch keeps keyboard and AX focus.
            row.addSubview(hitArea, positioned: .above, relativeTo: toggle)
            NSLayoutConstraint.activate([
                hitArea.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                hitArea.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                hitArea.topAnchor.constraint(equalTo: row.topAnchor),
                hitArea.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            ])
        } else if !(control is NSPopUpButton) {
            control.widthAnchor.constraint(equalToConstant: SettingsFormMetrics.valueWidth).isActive = true
        }
        return row
    }

    static func section(_ title: String, rows: [NSView]) -> NSView {
        section(title, content: group(rows))
    }

    static func section(_ title: String, content: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.identifier = .init("settingsSectionTitle")
        let section = NSStackView(views: [label, content])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 7
        content.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    static func group(_ rows: [NSView]) -> NSView {
        let surface = NSStackView(views: rows)
        surface.identifier = .init("settingsGroupSurface")
        surface.orientation = .vertical
        surface.alignment = .leading
        surface.distribution = .fill
        surface.spacing = 0
        for (index, row) in rows.enumerated() {
            row.widthAnchor.constraint(equalTo: surface.widthAnchor).isActive = true
            guard index > 0 else { continue }
            // Hiding a conditional row also hides its separator.
            let divider = NSView()
            divider.identifier = .init("settingsRowDivider")
            divider.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(divider, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate([
                divider.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
                divider.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -SettingsFormMetrics.horizontalInset),
                divider.topAnchor.constraint(equalTo: row.topAnchor),
                divider.heightAnchor.constraint(equalToConstant: 0.5),
            ])
        }
        return surface
    }

    static func page(_ sections: [NSView]) -> NSView {
        let scrollView = NSScrollView()
        let document = SettingsContentView()
        configureVerticalScrollView(scrollView, document: document)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        for section in sections {
            stack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            // The document follows the form's natural height so controls stay readable when the window shrinks.
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -6),
        ])
        return scrollView
    }

    static func configureVerticalScrollView(_ scrollView: NSScrollView, document: SettingsContentView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        document.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
        ])
    }

    static func divider() -> NSView {
        let divider = NSView()
        divider.identifier = .init("settingsDivider")
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return divider
    }
}

final class SettingsListActionButton: NSButton {
    static let textWidth: CGFloat = 116
    private var isHovered = false

    init(label: String = "", icon: NSImage? = nil, target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        bezelStyle = .regularSquare
        isBordered = false
        focusRingType = .none
        font = .systemFont(ofSize: 13, weight: .medium)
        title = label
        image = icon
        imagePosition = icon == nil ? .noImage : .imageOnly
        self.target = target
        self.action = action
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: super.intrinsicContentSize.width, height: 30)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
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
        let inKeyWindow = window?.isKeyWindow == true
        let focused = inKeyWindow && window?.firstResponder === self
        // Use an outline so hover preserves the text contrast on custom window backgrounds.
        if isEnabled, let color = contentTintColor, inKeyWindow && (focused || isHighlighted || isHovered) {
            color.withAlphaComponent(focused ? 0.7 : isHighlighted ? 0.5 : 0.22).setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            outline.lineWidth = 1
            outline.stroke()
        }
        super.draw(dirtyRect)
    }
}
