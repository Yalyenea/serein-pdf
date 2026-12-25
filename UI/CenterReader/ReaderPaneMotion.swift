import AppKit

@MainActor
enum ReaderPaneMotion {
    static let feedbackDuration: TimeInterval = 0.11
    private static let layoutDuration: TimeInterval = 0.18
    private static let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.75, 0.25, 1)

    static func isEnabled(in view: NSView) -> Bool {
        view.window?.isVisible == true && view.window?.inLiveResize == false
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func fade(_ view: NSView, duration: TimeInterval = feedbackDuration) {
        guard isEnabled(in: view) else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = duration
        transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(transition, forKey: kCATransition)
    }

    static func cancel(in view: NSView) {
        view.layer?.removeAnimation(forKey: kCATransition)
        view.layer?.removeAnimation(forKey: "paneMotion")
    }

    // PDFKit keeps its final viewport. Animate only the presentation layer,
    // with uniform scaling so text never stretches as the aspect ratio changes.
    static func enter(_ view: NSView, from origin: NSRect, to destination: NSRect) {
        guard let layer = view.layer, !origin.isEmpty, !destination.isEmpty else { return }
        let dx = origin.midX - destination.midX
        let dy = origin.midY - destination.midY
        let distance = hypot(dx, dy)
        let areaRatio = origin.width * origin.height / (destination.width * destination.height)
        guard distance > 1 || abs(areaRatio - 1) > 0.01 else { return }

        // Limit travel for distant swaps and keep the zoom centered regardless
        // of the anchor point AppKit chooses for the backing layer.
        let fraction = 18 / max(18, distance)
        let scale = min(1.05, max(0.95, sqrt(areaRatio)))
        var start = CATransform3DMakeScale(scale, scale, 1)
        start.m41 = dx * fraction + (0.5 - layer.anchorPoint.x) * destination.width * (1 - scale)
        start.m42 = dy * fraction + (0.5 - layer.anchorPoint.y) * destination.height * (1 - scale)
        let motion = CABasicAnimation(keyPath: "transform")
        motion.fromValue = start
        motion.toValue = CATransform3DIdentity
        motion.duration = layoutDuration
        motion.timingFunction = curve
        layer.add(motion, forKey: "paneMotion")
    }
}
