import AppKit

/// Status only. A drag or text selection on the page must pass through the notice.
final class ReaderNoticeView: GlassSurfaceView {
    let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let escape = NSTextField(labelWithString: "Esc")

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        escape.font = .systemFont(ofSize: 11)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        addSubview(label)
        addSubview(dot)
        addSubview(escape)
    }

    var preferredWidth: CGFloat {
        let extras = dot.isHidden ? 0 : 22 + ceil(escape.intrinsicContentSize.width)
        return 22 + ceil(label.intrinsicContentSize.width) + extras
    }

    override func layout() {
        super.layout()
        dot.frame = NSRect(x: 11, y: bounds.midY - 4, width: 8, height: 8)
        let hint = escape.intrinsicContentSize
        let hintRect = NSRect(x: bounds.maxX - 11 - ceil(hint.width), y: bounds.midY - hint.height / 2,
                              width: ceil(hint.width), height: hint.height)
        escape.frame = escape.frame(forAlignmentRect: hintRect)
        let start: CGFloat = dot.isHidden ? 11 : 26
        let end = escape.isHidden ? bounds.maxX - 11 : hintRect.minX - 7
        let height = label.intrinsicContentSize.height
        label.frame = label.frame(forAlignmentRect: NSRect(x: start, y: bounds.midY - height / 2,
                                                           width: max(0, end - start), height: height))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh(usesGlass: Bool, color: NSColor? = nil) {
        applyGlass(usesGlass, radius: TabChrome.glassHeight / 2)
        dot.isHidden = color == nil
        escape.isHidden = color == nil
        needsLayout = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = color?.withAlphaComponent(1).cgColor
            label.textColor = NightModeStyle.primaryTextColor
            escape.textColor = NightModeStyle.secondaryTextColor
        }
    }
}
