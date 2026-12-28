import AppKit

final class OverviewPageItemView: NSView {
    private var pageIndex = 0
    private var isCurrent = false
    private var isSelected = false
    private var isHovered = false
    var onSelect: ((Int) -> Void)?
    var onPress: ((Int, NSEvent) -> Bool)?
    var onDrag: ((Int, NSEvent) -> Void)?
    var onMenu: ((Int) -> NSMenu?)?
    private var dragOrigin: NSPoint?
    private var selectsOnRelease = false

    private let paper = NSView()
    private let imageView = NSImageView()
    private let pageLabel = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let ring = NSView()
    var thumbnailImage: NSImage? { imageView.image }
    var paperFrameInWindow: NSRect { convert(paperRect, to: nil) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [paper, imageView, dot, ring] { view.wantsLayer = true }
        paper.layer?.cornerRadius = 2
        paper.layer?.masksToBounds = true
        paper.layer?.borderWidth = 0.5
        ring.layer?.cornerRadius = 4
        ring.layer?.borderWidth = 1.5
        dot.layer?.cornerRadius = 2
        imageView.imageScaling = .scaleAxesIndependently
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
        isHovered = false
        pageLabel.stringValue = "\(index + 1)"
        setCurrent(current)
        setSelected(selected)
        refreshTheme()
    }

    func setCurrent(_ current: Bool) {
        isCurrent = current
        dot.isHidden = !current
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: current ? .semibold : .regular)
        needsLayout = true
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        ring.isHidden = !selected
        setAccessibilitySelected(selected)
        updateEmphasis()
    }

    func refreshTheme() {
        setAccessibilityLabel(L10n.text("Page \(pageIndex + 1)", "第 \(pageIndex + 1) 页"))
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

    private var paperRect: NSRect {
        var area = NSRect(x: 0, y: OverviewGridLayout.captionHeight, width: bounds.width,
                          height: bounds.height - OverviewGridLayout.captionHeight)
        // The image's point size tracks the render request; its bitmap keeps
        // the actual orientation and aspect of each page in a mixed document.
        if let rep = thumbnailImage?.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            let scale = min(area.width / CGFloat(rep.pixelsWide), area.height / CGFloat(rep.pixelsHigh))
            let w = (CGFloat(rep.pixelsWide) * scale).rounded(), h = (CGFloat(rep.pixelsHigh) * scale).rounded()
            area = NSRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        }
        return area
    }

    override func layout() {
        super.layout()
        paper.frame = paperRect
        imageView.frame = paper.bounds
        ring.frame = paper.frame.insetBy(dx: -2.5, dy: -2.5)
        pageLabel.sizeToFit()
        let x = ((bounds.width - pageLabel.frame.width) / 2).rounded()
        pageLabel.setFrameOrigin(NSPoint(x: x, y: 0))
        dot.frame = NSRect(x: x - 7, y: pageLabel.frame.midY - 2, width: 4, height: 4)
    }

    func setThumbnail(_ image: NSImage?) { imageView.image = image; needsLayout = true }
    func clearThumbnail() { setThumbnail(nil) }

    override func mouseEntered(with event: NSEvent) { isHovered = true; updateEmphasis() }
    override func mouseExited(with event: NSEvent) { isHovered = false; updateEmphasis() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        if let onPress {
            dragOrigin = event.locationInWindow
            selectsOnRelease = onPress(pageIndex, event)
        } else {
            onSelect?(pageIndex)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin,
              hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 4 else { return }
        dragOrigin = nil
        selectsOnRelease = false
        onDrag?(pageIndex, event)
    }

    override func mouseUp(with event: NSEvent) {
        dragOrigin = nil
        if selectsOnRelease { onSelect?(pageIndex) }
        selectsOnRelease = false
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?(pageIndex) }
    override func accessibilityPerformPress() -> Bool {
        onSelect?(pageIndex)
        return true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
