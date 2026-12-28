import AppKit

extension AppConfiguration.Layout {
    var usesGlass: Bool {
        if #available(macOS 26.0, *) { return glassEnabled }
        return false
    }
}

/// One material behind the split view keeps both sidebars and the gaps around
/// the paper continuous. The PDF and its editors retain their own solid colors.
final class ReaderWindowMaterial: NSVisualEffectView {
    private let tint = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .sidebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        tint.wantsLayer = true
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refreshTint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tint.layer?.backgroundColor = NightModeStyle.readerBackdropColor.withAlphaComponent(0.74).cgColor
        }
    }
}

private final class SidebarBackgroundView: NSView {
    var allowsWindowDrag = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        allowsWindowDrag
    }

    override func mouseDown(with event: NSEvent) {
        guard allowsWindowDrag,
              event.clickCount == 1,
              let window,
              window.isMovable,
              window.styleMask.contains(.fullScreen) == false else {
            super.mouseDown(with: event)
            return
        }

        window.performDrag(with: event)
    }
}

class SidebarMaterialView: NSView {
    private let tintView = SidebarBackgroundView()

    var tintAlpha: CGFloat {
        tintView.layer?.backgroundColor?.alpha ?? 0
    }

    var allowsWindowDragFromBackground: Bool {
        get { tintView.allowsWindowDrag }
        set { tintView.allowsWindowDrag = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureMaterial()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurface()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applySurface()
    }

    var usesWindowMaterial = false {
        didSet {
            if usesWindowMaterial != oldValue { applySurface() }
        }
    }

    func applySurface() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // The floating host supplies its own background while it borrows a sidebar.
            let surface = usesWindowMaterial || superview is GlassSurfaceView
                ? NSColor.clear : NightModeStyle.readerBackdropColor
            layer?.backgroundColor = surface.cgColor
            tintView.layer?.backgroundColor = surface.cgColor
        }
    }

    private func configureMaterial() {
        wantsLayer = true
        layer?.masksToBounds = true

        tintView.wantsLayer = true
        tintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintView, positioned: .below, relativeTo: nil)

        NSLayoutConstraint.activate([
            tintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintView.topAnchor.constraint(equalTo: topAnchor),
            tintView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applySurface()
    }
}

#if DEBUG
extension SidebarMaterialView {
    var testingBackgroundView: NSView {
        tintView
    }
}
#endif
