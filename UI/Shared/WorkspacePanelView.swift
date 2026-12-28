import AppKit

/// The material sits behind the controls so changing it never replaces a field editor.
class GlassSurfaceView: NSView {
    private var material: NSView?

    func applyGlass(_ enabled: Bool, radius: CGFloat) {
        wantsLayer = true
        if #available(macOS 26, *), enabled {
            let glass: NSGlassEffectView
            if let existing = material as? NSGlassEffectView {
                glass = existing
            } else {
                glass = NSGlassEffectView(frame: bounds)
                glass.autoresizingMask = [.width, .height]
                glass.style = .regular
                glass.setAccessibilityElement(false)
                addSubview(glass, positioned: .below, relativeTo: nil)
                material = glass
            }
            glass.cornerRadius = radius
            glass.refreshSelectionTint()
        } else {
            material?.removeFromSuperview()
            material = nil
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerCurve = .continuous
            layer?.cornerRadius = radius
            layer?.masksToBounds = material == nil
            layer?.backgroundColor = material == nil
                ? NightModeStyle.readerBackdropColor.withAlphaComponent(0.96).cgColor : nil
            layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.14).cgColor
            layer?.borderWidth = material == nil ? 0.5 : 0
        }
    }
}

extension AppConfiguration.PaneStyle {
    var panelInset: CGFloat { self == .comfortable ? 4 : 0 }
}

/// The reader and Settings share the same solid content surface over the window material.
class WorkspacePanelView: NSView {
    override var isFlipped: Bool { true }

    func apply(_ style: AppConfiguration.PaneStyle) {
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = style == .comfortable
        layer?.cornerRadius = style == .comfortable ? 10 : 0
        layer?.borderWidth = style == .comfortable ? 0.5 : 0
        refreshChromeColors()
    }

    func refreshChromeColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NightModeStyle.readerBackdropColor.cgColor
            layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.10).cgColor
        }
    }
}

@available(macOS 26, *)
extension NSGlassEffectView {
    @MainActor
    static func selection(in host: NSView, alignedWith target: NSView, identifier: String) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.identifier = .init(identifier)
        glass.style = .regular
        glass.cornerRadius = TabChrome.glassRadius
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.setAccessibilityElement(false)
        host.addSubview(glass, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: target.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: target.trailingAnchor),
            glass.centerYAnchor.constraint(equalTo: target.centerYAnchor),
            glass.heightAnchor.constraint(equalToConstant: TabChrome.glassHeight),
        ])
        return glass
    }

    func refreshSelectionTint() {
        // A custom window color may invert the theme. Only override the material,
        // keeping the surrounding view's appearance as the source of theme colors.
        let host = superview?.effectiveAppearance ?? effectiveAppearance
        host.performAsCurrentDrawingAppearance {
            let background = ThemeHexColor(color: NightModeStyle.readerBackdropColor)!
            let dark = background.components.luminance <= 0.179
            let inverted = dark != (host.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            let override = inverted ? NSAppearance(named: dark ? .darkAqua : .aqua) : nil
            if appearance?.name != override?.name { appearance = override }
            tintColor = NightModeStyle.readerBackdropColor.usingColorSpace(.sRGB)?.withAlphaComponent(inverted ? 0.55 : 0.16)
        }
    }
}
