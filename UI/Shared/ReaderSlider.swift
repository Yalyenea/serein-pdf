import AppKit

final class ReaderSlider: NSSlider {
    static func readingFocusWidth() -> ReaderSlider {
        ReaderSlider(
            "readingFocusCustomWidthSlider", value: ReadingFocusSettings.default.customWidthRatio,
            range: ReadingFocusSettings.minimumCustomWidthRatio...ReadingFocusSettings.maximumCustomWidthRatio,
            tickInterval: 0.10
        )
    }

    static func readingFocusHeight() -> ReaderSlider {
        ReaderSlider(
            "readingFocusHeightSlider", value: ReadingFocusSettings.default.height,
            range: ReadingFocusSettings.minimumHeight...ReadingFocusSettings.maximumHeight,
            tickInterval: 24
        )
    }

    var tickColor = NSColor.labelColor {
        didSet { if tickColor != oldValue { needsDisplay = true } }
    }

    init(_ id: String, value: CGFloat, range: ClosedRange<CGFloat>, tickInterval: CGFloat) {
        super.init(frame: .zero)
        cell = TrackCell()
        identifier = .init(id)
        controlSize = .small
        minValue = Double(range.lowerBound)
        maxValue = Double(range.upperBound)
        doubleValue = Double(value)
        numberOfTickMarks = Int(((range.upperBound - range.lowerBound) / tickInterval).rounded()) + 1
        allowsTickMarkValuesOnly = false
        isContinuous = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private final class TrackCell: NSSliderCell {
        // AppKit's standard track draws its own ticks below the bar. Draw both in one pass.
        override func drawTickMarks() {}

        override func drawBar(inside bar: NSRect, flipped: Bool) {
            super.drawBar(inside: bar, flipped: flipped)
            guard let slider = controlView as? ReaderSlider, numberOfTickMarks > 2 else { return }
            let knob = knobRect(flipped: flipped)
            let travel = bar.insetBy(dx: knob.width / 2, dy: 0)
            let step = travel.width / CGFloat(numberOfTickMarks - 1)
            let dots = NSBezierPath()
            for index in 1..<(numberOfTickMarks - 1) {
                let center = travel.minX + step * CGFloat(index)
                let dot = NSRect(x: center - 1.5, y: bar.midY - 1.5, width: 3, height: 3)
                if !knob.intersects(dot) { dots.appendOval(in: dot) }
            }
            slider.tickColor.withAlphaComponent(isEnabled ? 0.74 : 0.24).setFill()
            dots.fill()
        }
    }
}
