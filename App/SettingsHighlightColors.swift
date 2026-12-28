import AppKit

@MainActor
final class SettingsHighlightColors: NSObject {
    private let swatches = HighlightSwatches()
    private let well = NSColorWell()
    private let value = NSTextField()
    private let reset = ReaderCardButton()
    private let preview = InkSample()
    private var preferences = HighlightPreferences()
    private var displayedHex = ""
    var onChange: ((HighlightPreferences) -> Void)?

    func rows() -> [NSView] {
        swatches.identifier = .init("highlightFavorites")
        swatches.onSelect = { [weak self] index in
            guard let self, index != self.preferences.selectedIndex else { return }
            var updated = self.preferences
            updated.selectedIndex = index
            self.onChange?(updated)
        }
        reset.identifier = .init("resetHighlightColors")
        reset.toolTip = L10n.text("Restore preset colors", "还原预设颜色")
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: reset.toolTip)
        reset.target = self
        reset.action = #selector(showResetMenu)
        well.identifier = .init("highlightColorWell")
        well.colorWellStyle = .minimal
        well.supportsAlpha = false
        well.isContinuous = false
        well.target = self
        well.action = #selector(changeColor)
        well.setAccessibilityLabel(L10n.text("Choose a highlight color", "选取高亮颜色"))
        well.toolTip = L10n.text("Customize the selected color", "自定义选中的颜色")
        value.identifier = .init("highlightColorHex")
        value.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        value.alignment = .center
        value.placeholderString = "#RRGGBB"
        value.setAccessibilityLabel(L10n.text("Hex color", "十六进制色值"))
        value.target = self
        value.action = #selector(changeHex)
        value.cell?.sendsActionOnEndEditing = true
        let favorites = NSStackView(views: [swatches, NSView(), reset])
        let edit = NSStackView(views: [preview, NSView(), value, well])
        for stack in [favorites, edit] {
            stack.alignment = .centerY
            stack.spacing = 5
        }
        NSLayoutConstraint.activate([
            swatches.widthAnchor.constraint(equalToConstant: swatches.intrinsicContentSize.width),
            swatches.heightAnchor.constraint(equalToConstant: 26),
            reset.widthAnchor.constraint(equalToConstant: 26),
            value.widthAnchor.constraint(equalToConstant: 84),
            well.widthAnchor.constraint(equalToConstant: 26),
            well.heightAnchor.constraint(equalToConstant: 24),
            preview.widthAnchor.constraint(equalToConstant: 70),
            preview.heightAnchor.constraint(equalToConstant: 24),
        ])
        return [
            SettingsForm.row(L10n.text("Highlight colors", "常用高亮色"), favorites),
            SettingsForm.row(L10n.text("Selected color", "所选颜色"), edit),
        ]
    }

    func apply(_ preferences: HighlightPreferences) {
        let hasDraft = self.preferences == preferences && value.currentEditor().map { $0.string != displayedHex } == true
        self.preferences = preferences
        let color = preferences.current
        swatches.display(preferences.colors, selected: preferences.selectedIndex)
        preview.color = color
        let ink = NightModeStyle.highlightColor(for: color, appearance: swatches.effectiveAppearance)
        well.color = ink.withAlphaComponent(1)
        displayedHex = ThemeHexColor(color: ink)!.hexString.uppercased()
        if !hasDraft && value.stringValue != displayedHex { value.stringValue = displayedHex }
        reset.isEnabled = preferences.colors != HighlightColor.presets
    }

    @objc private func changeColor() {
        guard let color = ThemeHexColor(color: well.color) else { return }
        guard color.hexString.uppercased() != displayedHex else { return }
        setColor(.custom(color))
    }

    @objc private func changeHex() {
        let input = value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hex = ThemeHexColor(hex: input.hasPrefix("#") ? input : "#" + input) else {
            NSSound.beep()
            value.stringValue = displayedHex
            value.selectText(nil)
            return
        }
        // An unchanged field must keep its theme-aware preset.
        if hex.hexString.uppercased() == displayedHex {
            value.stringValue = displayedHex
            return
        }
        setColor(.custom(hex))
    }

    private func setColor(_ color: HighlightColor) {
        var updated = preferences
        let slot = updated.selectedIndex
        updated.colors[slot] = color
        if updated == preferences { apply(preferences) }
        else { onChange?(updated) }
    }

    @objc private func showResetMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = menu.addItem(withTitle: L10n.text("Restore This Color", "还原当前颜色"),
                                   action: #selector(resetCurrent), keyEquivalent: "")
        current.target = self
        current.isEnabled = preferences.current != HighlightColor.presets[preferences.selectedIndex]
        let all = menu.addItem(withTitle: L10n.text("Restore All Six Colors", "还原全部六色"),
                               action: #selector(resetAll), keyEquivalent: "")
        all.target = self
        menu.popUp(positioning: nil, at: .init(x: 0, y: reset.bounds.maxY + 4), in: reset)
    }

    @objc func resetCurrent() { setColor(HighlightColor.presets[preferences.selectedIndex]) }

    @objc func resetAll() {
        var updated = preferences
        updated.colors = HighlightColor.presets
        onChange?(updated)
    }

    private final class InkSample: NSView {
        var color: HighlightColor = .default { didSet { needsDisplay = true } }

        override func draw(_ dirtyRect: NSRect) {
            let ink = NightModeStyle.highlightColor(for: color, appearance: effectiveAppearance)
            let text = L10n.text("Sample", "高亮示例") as NSString
            let font = NSFont.systemFont(ofSize: 12, weight: .medium)
            let size = text.size(withAttributes: [.font: font])
            let line = NSRect(x: bounds.minX + 2, y: floor(bounds.midY - size.height / 2),
                              width: ceil(size.width), height: ceil(size.height))
            let paper = NightModeStyle.pageBackgroundColor.usingColorSpace(.sRGB)!
            let fill = paper.blended(withFraction: ink.alphaComponent, of: ink.withAlphaComponent(1))!
            fill.setFill()
            NSBezierPath(roundedRect: line.insetBy(dx: -2, dy: -1), xRadius: 3, yRadius: 3).fill()
            let dark = ThemeHexColor(color: fill)!.components.luminance < 0.179
            text.draw(in: line, withAttributes: [.font: font, .foregroundColor: dark ? NSColor.white : NSColor.black])
        }
    }
}
