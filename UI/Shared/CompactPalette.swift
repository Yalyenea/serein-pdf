import AppKit

final class CompactPalettePanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent) -> Void)?

    init(size: NSSize, title: String, styleMask: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask, backing: .buffered, defer: false)
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        level = .modalPanel
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onFlagsChanged?(event) }
        if event.type == .keyDown, onKeyEvent?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKeyEvent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    func center(relativeTo parentWindow: NSWindow?) {
        let target = parentWindow?.frame ?? NSScreen.main?.visibleFrame ?? frame
        setFrameOrigin(NSPoint(
            x: target.midX - frame.width / 2,
            y: target.midY - frame.height / 2
        ))
    }

    func positionNearTop(relativeTo parentWindow: NSWindow?, topOffset: CGFloat) {
        let target = parentWindow?.frame ?? NSScreen.main?.visibleFrame ?? frame
        let visible = parentWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? target
        setFrameOrigin(NSPoint(
            x: min(max(target.midX - frame.width / 2, visible.minX), visible.maxX - frame.width),
            y: min(max(target.maxY - frame.height - topOffset, visible.minY), visible.maxY - frame.height)
        ))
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
        titleLabel.textColor = isActive ? NightModeStyle.highlightColor(for: .pink, appearance: effectiveAppearance) : NightModeStyle.primaryTextColor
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
