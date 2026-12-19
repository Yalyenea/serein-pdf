import AppKit

/// Tabs and page counters use the same one-based split order.
final class PaneNumberLabel: NSTextField {
    private var numbers: [Int] = []
    private var focused: Int?

    func configure(_ numbers: [Int], focused: Int?) {
        self.numbers = numbers
        self.focused = focused
        isHidden = numbers.isEmpty
        guard !numbers.isEmpty else { return }
        wantsLayer = true
        layer?.cornerRadius = 4
        alignment = .center
        refreshColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    func refreshColors() {
        guard !numbers.isEmpty else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let label = NSMutableAttributedString()
            for number in numbers {
                let active = number == focused
                let text = label.length == 0 ? " \(number)" : " · \(number)"
                label.append(NSAttributedString(string: text, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: active ? .bold : .regular),
                    .foregroundColor: active ? NightModeStyle.primaryTextColor : NightModeStyle.secondaryTextColor,
                ]))
            }
            label.append(NSAttributedString(string: " ", attributes: label.attributes(at: label.length - 1, effectiveRange: nil)))
            attributedStringValue = label
            layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.09).cgColor
            let list = numbers.map(String.init).joined(separator: ", ")
            setAccessibilityLabel(L10n.text("Panes \(list)", "窗格 \(list)"))
        }
    }
}
