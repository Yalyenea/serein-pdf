import AppKit

final class OverviewPageItemView: NSView {
    private var pageIndex = 0
    private var isCurrent = false
    private var isSelected = false
    private var isHovered = false
    var onSelect: ((Int) -> Void)?

    private let paper = NSView()
    private let imageView = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let ring = NSView()
    var thumbnailImage: NSImage? { imageView.image }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [paper, imageView, dot, ring] { view.wantsLayer = true }
        paper.layer?.cornerRadius = 2
        paper.layer?.masksToBounds = true
        paper.layer?.borderWidth = 0.5
        ring.layer?.cornerRadius = 4
        ring.layer?.borderWidth = 1.5
        dot.layer?.cornerRadius = 2
        imageView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(paper)
        paper.addSubview(imageView)
        addSubview(ring)
        addSubview(pageLabel)
        addSubview(dot)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil
        ))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(index: Int, current: Bool, selected: Bool) {
        pageIndex = index
        isCurrent = current
        isHovered = false
        dot.isHidden = !current
        pageLabel.stringValue = "\(index + 1)"
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: current ? .semibold : .regular)
        setAccessibilityLabel(L10n.text("Page \(index + 1)", "第 \(index + 1) 页"))
        setSelected(selected)
        refreshTheme()
        needsLayout = true
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        ring.isHidden = !selected
        setAccessibilitySelected(selected)
        updateEmphasis()
    }

    func refreshTheme() {
        imageView.contentFilters = NightModeStyle.makePDFContentFilters(for: effectiveAppearance)
        let theme = ThemeManager.shared.snapshot.descriptor(for: effectiveAppearance)
        let ink = theme.color(for: .primaryText, appearance: effectiveAppearance)
        paper.layer?.backgroundColor = theme.color(for: .pageBackground, appearance: effectiveAppearance).cgColor
        ring.layer?.borderColor = ink.cgColor
        dot.layer?.backgroundColor = ink.cgColor
        updateEmphasis()
    }

    private func updateEmphasis() {
        let theme = ThemeManager.shared.snapshot.descriptor(for: effectiveAppearance)
        let color = theme.color(for: isHovered ? .primaryText : .chromeStroke, appearance: effectiveAppearance)
        paper.layer?.borderColor = color.withAlphaComponent(isHovered ? 0.9 : 0.58).cgColor
        let role: ThemeColorRole = isCurrent || isSelected || isHovered ? .primaryText : .secondaryText
        pageLabel.textColor = theme.color(for: role, appearance: effectiveAppearance)
    }

    override func layout() {
        super.layout()
        paper.frame = NSRect(x: 0, y: OverviewGridLayout.captionHeight, width: bounds.width,
                             height: bounds.height - OverviewGridLayout.captionHeight)
        imageView.frame = paper.bounds
        ring.frame = paper.frame.insetBy(dx: -2.5, dy: -2.5)
        pageLabel.sizeToFit()
        let x = ((bounds.width - pageLabel.frame.width) / 2).rounded()
        pageLabel.setFrameOrigin(NSPoint(x: x, y: 0))
        dot.frame = NSRect(x: x - 7, y: pageLabel.frame.midY - 2, width: 4, height: 4)
    }

    func setThumbnail(_ image: NSImage?) { imageView.image = image }
    func clearThumbnail() { imageView.image = nil }

    override func mouseEntered(with event: NSEvent) { isHovered = true; updateEmphasis() }
    override func mouseExited(with event: NSEvent) { isHovered = false; updateEmphasis() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) { onSelect?(pageIndex) }
    override func accessibilityPerformPress() -> Bool {
        onSelect?(pageIndex)
        return true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
