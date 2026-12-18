import AppKit

extension AppConfiguration.PaneStyle {
    var panelInset: CGFloat { self == .comfortable ? 4 : 0 }
}

/// The reader and Settings share the same solid content surface over the window material.
final class WorkspacePanelView: NSView {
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
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tintColor = NightModeStyle.readerBackdropColor.withAlphaComponent(0.16)
        }
    }
}
