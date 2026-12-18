import AppKit

/// Both settings previews use the same flipped coordinates and resolved theme.
@MainActor
struct SettingsReaderIllustration: Equatable {
    let mode: TabPresentationMode
    let paneStyle: AppConfiguration.PaneStyle
    let usesGlass: Bool

    func draw(in frame: NSRect, theme: ThemeDescriptor, appearance: NSAppearance, sampleText: Bool) {
        guard frame.width > 160, frame.height > 60 else { return }
        func color(_ role: ThemeColorRole) -> NSColor { theme.color(for: role, appearance: appearance) }
        let ink = color(.primaryText)
        let divider = ink.withAlphaComponent(0.17)
        let window = NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6)
        let vertical = mode == .verticalSidebar
        let barHeight: CGFloat = sampleText ? 21 : 18
        let centerY = frame.minY + barHeight / 2
        let left = vertical ? max(56, (frame.width * 0.21).rounded()) : 0
        let right = max(66, (frame.width * 0.21).rounded())
        let rightX = frame.maxX - right
        let top = vertical ? frame.minY : frame.minY + barHeight
        let area = NSRect(x: frame.minX + left, y: top, width: frame.width - left - right, height: frame.maxY - top)

        NSGraphicsContext.saveGraphicsState()
        window.addClip()
        color(.readerBackdrop).setFill()
        window.fill()
        if usesGlass {
            ink.withAlphaComponent(0.045).setFill()
            window.fill()
        } else if !vertical && paneStyle == .compact {
            color(.titlebarSurface).setFill()
            NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: barHeight).fill()
        }
        ink.withAlphaComponent(0.34).setFill()
        for index in 0..<3 {
            NSBezierPath(ovalIn: NSRect(x: frame.minX + 6 + CGFloat(index) * 7, y: centerY - 2,
                                      width: 4, height: 4)).fill()
        }
        let entry = NSRect(x: frame.minX + 31, y: centerY - 4, width: 10, height: 8)
        if vertical { drawSidebarEntry(in: entry, ink: ink) }
        let tabWidth = vertical ? left - 8 : min(56, floor((rightX - entry.minX - 14) / 3))
        for index in 0..<3 {
            let offset = CGFloat(index)
            let tab = vertical
                ? NSRect(x: frame.minX + 4, y: frame.minY + barHeight + offset * 15, width: tabWidth, height: 13)
                : NSRect(x: entry.minX + offset * (tabWidth + 4), y: frame.minY, width: tabWidth, height: barHeight)
            drawMiniTab(tab, active: index == 0, vertical: vertical, ink: ink,
                        selection: color(.selectedChromeBackground).withAlphaComponent(TabChrome.selectionOpacity))
        }
        let toggle = NSRect(x: frame.maxX - 15, y: entry.minY, width: entry.width, height: entry.height)
        drawSidebarEntry(in: toggle, trailing: true, ink: ink)
        SettingsOutlinePreview.drawModes(center: NSPoint(x: (rightX + toggle.minX) / 2, y: centerY),
                                         width: toggle.minX - rightX, ink: ink)
        ink.withAlphaComponent(0.3).setFill()
        for (index, fraction) in [0.86, 0.54, 0.70].enumerated() {
            NSRect(x: rightX + 8, y: centerY + 12 + CGFloat(index) * 7,
                   width: (right - 16) * fraction, height: 1.5).fill()
        }

        let framed = paneStyle == .comfortable
        let inset: CGFloat = framed ? 3 : 0
        let paper = area.insetBy(dx: inset, dy: inset)
        let radius: CGFloat = framed ? 4 : 0
        let panel = NSBezierPath(roundedRect: paper, xRadius: radius, yRadius: radius)
        color(.pageBackground).setFill()
        panel.fill()
        divider.setStroke()
        if framed {
            panel.lineWidth = 0.75
            panel.stroke()
        } else {
            divider.setFill()
            if vertical { NSRect(x: area.minX, y: top, width: 0.75, height: area.height).fill() }
            NSRect(x: area.maxX, y: top, width: 0.75, height: area.height).fill()
        }
        let text: NSColor = switch theme.pdfStyle {
        case .none, .paper: .black
        case .darkPaper: color(.pageForeground)
        }
        if sampleText {
            drawSample(in: paper, ink: text)
        } else {
            drawLines(in: paper, ink: color(.pageForeground))
        }
        NSGraphicsContext.restoreGraphicsState()
        divider.setStroke()
        window.lineWidth = 1
        window.stroke()
    }

    private func drawLines(in paper: NSRect, ink: NSColor) {
        let text = paper.insetBy(dx: paper.width * 0.16, dy: paper.height * 0.18)
        ink.withAlphaComponent(0.62).setFill()
        NSRect(x: text.minX, y: text.minY, width: text.width * 0.57, height: 3).fill()
        ink.withAlphaComponent(0.32).setFill()
        for (index, fraction) in [1.0, 0.92, 0.71, 1.0, 0.94, 0.76].enumerated() {
            let line = CGFloat(index) + (index < 3 ? 1.6 : 2.5)
            NSRect(x: text.minX, y: text.minY + line * text.height / 8, width: text.width * fraction, height: 1.5).fill()
        }
    }

    private func drawSample(in paper: NSRect, ink: NSColor) {
        let scale = min(paper.height / 168, paper.width / 128)
        let serif = NSFont.systemFont(ofSize: 24).fontDescriptor.withDesign(.serif)!
        let text = paper.insetBy(dx: paper.width * 0.13, dy: paper.height * 0.16)
        let title = NSAttributedString(string: "Serein", attributes: [
            .font: NSFont(descriptor: serif, size: 23 * scale)!, .foregroundColor: ink,
        ])
        title.draw(at: text.origin)
        let body = NSAttributedString(string: L10n.text(
            "Morning light fell across the desk. A breeze stirred the curtain.\n\nShe turned the page.",
            "晨光斜照书桌，微风拂动窗帘。\n\n她翻过一页。"
        ), attributes: [.font: NSFont(descriptor: serif, size: 10 * scale)!, .foregroundColor: ink])
        let bodyRect = text.divided(atDistance: title.size().height + 10 * scale, from: .minYEdge).remainder
        body.draw(with: bodyRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    private func drawSidebarEntry(in frame: NSRect, trailing: Bool = false, ink: NSColor) {
        ink.withAlphaComponent(0.55).setStroke()
        let outline = NSBezierPath(roundedRect: frame, xRadius: 1.5, yRadius: 1.5)
        let x = trailing ? frame.maxX - 3.5 : frame.minX + 3.5
        outline.move(to: NSPoint(x: x, y: frame.minY))
        outline.line(to: NSPoint(x: x, y: frame.maxY))
        outline.lineWidth = 0.75
        outline.stroke()
    }

    private func drawMiniTab(_ frame: NSRect, active: Bool, vertical: Bool, ink: NSColor, selection: NSColor) {
        let glass = usesGlass && active
        let selected = glass ? ink.withAlphaComponent(0.13) : selection
        let background = active ? selected : NSColor.clear
        background.setFill()
        if vertical || glass {
            let visible = glass ? frame.insetBy(dx: 0, dy: 1) : frame
            NSBezierPath(roundedRect: visible, xRadius: 3, yRadius: 3).fill()
        } else {
            frame.fill()
        }

        if active && !glass {
            ink.withAlphaComponent(TabChrome.ruleOpacity).setFill()
            let rule = vertical
                ? NSRect(x: frame.minX + 1, y: frame.minY + 2, width: 1, height: frame.height - 4)
                : NSRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1)
            NSBezierPath.fill(rule)
        }
        ink.withAlphaComponent(active ? 0.85 : 0.40).setFill()
        NSBezierPath.fill(NSRect(x: frame.minX + 6, y: frame.midY - 1, width: frame.width * 0.57, height: 1.5))
    }
}

@MainActor
private enum SettingsOutlinePreview {
    static func drawModes(center: NSPoint, width: CGFloat, ink: NSColor) {
        let symbols = RightSidebarMode.allCases.map(\.symbol)
        let segmentWidth = min(14, floor((width - 8) / CGFloat(symbols.count)))
        let start = center.x - segmentWidth * CGFloat(symbols.count) / 2
        for (index, symbol) in symbols.enumerated() {
            let segment = NSRect(x: start + CGFloat(index) * segmentWidth, y: center.y - 5, width: segmentWidth, height: 10)
            if index == 0 {
                ink.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: segment, xRadius: 2, yRadius: 2).fill()
            }
            let tint = ink.withAlphaComponent(index == 0 ? 0.78 : 0.5)
            let configuration = NSImage.SymbolConfiguration(pointSize: 7, weight: .medium)
                .applying(.init(paletteColors: [tint]))
            guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { continue }
            let glyph = NSRect(x: segment.midX - icon.size.width / 2, y: center.y - icon.size.height / 2,
                               width: icon.size.width, height: icon.size.height)
            icon.draw(in: glyph, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
