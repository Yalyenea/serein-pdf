import AppKit

final class ThemedSearchFieldCell: NSSearchFieldCell {
    var drawsPanel = true
    private let cornerRadius: CGFloat = 6
    private(set) var strokeColor: NSColor = .clear

    func applyTheme(to searchField: NSSearchField, placeholder: String) {
        backgroundColor = drawsPanel ? NightModeStyle.selectedChromeBackgroundColor : .clear
        strokeColor = NightModeStyle.chromeStrokeColor.withAlphaComponent(0.32)
        searchField.textColor = NightModeStyle.primaryTextColor
        let symbol = NSImage.SymbolConfiguration(pointSize: drawsPanel ? 11 : 13, weight: .regular)
            .applying(.init(paletteColors: [NightModeStyle.secondaryTextColor]))
        searchButtonCell?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbol)
        cancelButtonCell?.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbol)
        if let editor = searchField.currentEditor() as? NSTextView {
            styleEditor(editor)
        }
        searchField.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NightModeStyle.tertiaryTextColor,
                .font: searchField.font ?? NSFont.systemFont(ofSize: 11.5),
            ]
        )
        searchField.needsDisplay = true
    }

    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)
        if let textView = editor as? NSTextView { styleEditor(textView) }
        return editor
    }

    private func styleEditor(_ editor: NSTextView) {
        editor.drawsBackground = false
        editor.textColor = NightModeStyle.primaryTextColor
        editor.insertionPointColor = NightModeStyle.primaryTextColor
        editor.selectedTextAttributes = [
            .backgroundColor: NightModeStyle.secondaryTextColor.withAlphaComponent(0.24),
            .foregroundColor: NightModeStyle.primaryTextColor,
        ]
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        let text = super.searchTextRect(forBounds: rect)
        return text.divided(atDistance: 4, from: .minXEdge).remainder
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        if !drawsPanel {
            let focused = (controlView as? NSSearchField)?.currentEditor() != nil
            NightModeStyle.secondaryTextColor.withAlphaComponent(focused ? 0.7 : 0.2).setFill()
            NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()
            drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        backgroundColor!.setFill()
        NSBezierPath(
            roundedRect: cellFrame,
            xRadius: cornerRadius,
            yRadius: cornerRadius
        ).fill()
        strokeColor.setStroke()
        let borderPath = NSBezierPath(
            roundedRect: cellFrame.insetBy(dx: 0.5, dy: 0.5),
            xRadius: cornerRadius - 0.5,
            yRadius: cornerRadius - 0.5
        )
        borderPath.lineWidth = 1
        borderPath.stroke()
        NSGraphicsContext.restoreGraphicsState()
        drawInterior(withFrame: cellFrame, in: controlView)
    }
}
