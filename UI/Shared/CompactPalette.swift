import AppKit

final class CompactPalettePanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent) -> Void)?
    let surface: GlassSurfaceView
    var usesGlass = false {
        didSet { if oldValue != usesGlass { refreshSurface() } }
    }

    init(size: NSSize, title: String, surface: GlassSurfaceView = GlassSurfaceView()) {
        self.surface = surface
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        self.title = title
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        level = .modalPanel
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = .fullScreenAuxiliary
        contentView = surface
        refreshSurface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func refreshSurface() {
        surface.applyGlass(usesGlass, radius: 14)
        invalidateShadow()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onFlagsChanged?(event) }
        if event.type == .keyDown, onKeyEvent?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKeyEvent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    // Borderless windows have no close button for the File menu to invoke.
    override func performClose(_ sender: Any?) {
        if let windowController { windowController.close() }
        else { close() }
    }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    func position(relativeTo parentWindow: NSWindow?, topOffset: CGFloat? = nil) {
        let target = parentWindow?.frame ?? NSScreen.main?.visibleFrame ?? frame
        let visible = (parentWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? target).insetBy(dx: 12, dy: 12)
        let y = topOffset.map { target.maxY - frame.height - $0 } ?? (target.midY - frame.height / 2)
        setFrameOrigin(NSPoint(
            x: min(max(target.midX - frame.width / 2, visible.minX), visible.maxX - frame.width),
            y: min(max(y, visible.minY), visible.maxY - frame.height)
        ))
    }
}

final class PaletteSearchField: NSSearchField {
    private let searchCell = ThemedSearchFieldCell(textCell: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cell = searchCell
        isEditable = true
        isSelectable = true
        isBezeled = true
        bezelStyle = .squareBezel
        focusRingType = .none
        drawsBackground = false
        font = .systemFont(ofSize: 14)
        sendsSearchStringImmediately = true
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshTheme(placeholder: String) {
        searchCell.applyTheme(to: self, placeholder: placeholder)
        setAccessibilityLabel(placeholder)
    }
}

extension ThemedTableRowView {
    static func paletteRow(hover: Bool = true) -> ThemedTableRowView {
        let row = ThemedTableRowView()
        row.selectionCornerRadius = 8
        row.selectionInsets = NSSize(width: 0, height: 1)
        if hover { row.enableHover() }
        return row
    }
}

final class PaletteListRow: NSTableCellView {
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .systemFont(ofSize: 11)
        detail.lineBreakMode = .byTruncatingMiddle
        detail.alignment = .right
        for child in [icon, name, detail] {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            child.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            detail.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 8),
            detail.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.34),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, subtitle: String, symbol: String, marked: Bool = false) {
        name.stringValue = title
        name.textColor = NightModeStyle.primaryTextColor
        detail.stringValue = subtitle
        detail.textColor = NightModeStyle.secondaryTextColor
        icon.image = NSImage(systemSymbolName: symbol,
            accessibilityDescription: marked ? L10n.text("Selected PDF", "已选 PDF") : nil)
        icon.contentTintColor = marked ? NightModeStyle.primaryTextColor : NightModeStyle.secondaryTextColor
    }
}

extension NSTextField {
    func setPaletteHints(_ hints: [(String, String)]) {
        let result = NSMutableAttributedString()
        for (key, title) in hints {
            let space = result.length == 0 ? "" : "      "
            result.append(NSAttributedString(string: space + key, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NightModeStyle.primaryTextColor,
            ]))
            result.append(NSAttributedString(string: "  " + title, attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NightModeStyle.secondaryTextColor,
            ]))
        }
        attributedStringValue = result
    }
}

final class CompactPaletteRowView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let trailingLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        detailLabel.font = .systemFont(ofSize: 10)
        trailingLabel.font = .systemFont(ofSize: 10)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.lineBreakMode = .byTruncatingMiddle
        trailingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [titleLabel, detailLabel, trailingLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingLabel.leadingAnchor, constant: -12),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            trailingLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            trailingLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, detail: String, trailing: String = "", isActive: Bool = false, tooltip: String? = nil) {
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        trailingLabel.stringValue = trailing
        titleLabel.textColor = NightModeStyle.primaryTextColor
        titleLabel.font = .systemFont(ofSize: 13, weight: isActive ? .semibold : .medium)
        detailLabel.textColor = NightModeStyle.secondaryTextColor
        trailingLabel.textColor = NightModeStyle.tertiaryTextColor
        toolTip = tooltip
    }
}

final class KeyForwardingTableView: NSTableView {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}
