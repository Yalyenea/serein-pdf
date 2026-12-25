import AppKit

/// Tabs, switcher rows, and page counters share the same borderless one-based split order.
final class PaneNumberLabel: NSTextField {
    private var numbers: [Int] = []
    private var focused: Int?

    func configure(_ numbers: [Int], focused: Int?) {
        self.numbers = numbers
        self.focused = focused
        isHidden = numbers.isEmpty
        guard !numbers.isEmpty else { return }
        drawsBackground = false
        isBordered = false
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
            let separatorAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                .foregroundColor: NightModeStyle.tertiaryTextColor.withAlphaComponent(0.65),
            ]
            for (index, number) in numbers.enumerated() {
                if index > 0 {
                    label.append(NSAttributedString(string: "·", attributes: separatorAttributes))
                }
                let active = number == focused
                label.append(NSAttributedString(string: "\(number)", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: active ? .semibold : .regular),
                    .foregroundColor: active ? NightModeStyle.primaryTextColor : NightModeStyle.tertiaryTextColor,
                ]))
            }
            attributedStringValue = label
            let list = numbers.map(String.init).joined(separator: ", ")
            setAccessibilityLabel(L10n.text("Panes \(list)", "窗格 \(list)"))
        }
    }
}
