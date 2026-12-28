import AppKit

final class PDFMarkupInspector: NSViewController {
    private let textMode: Bool
    private var style: PDFMarkupStyle
    private let font = NSPopUpButton()
    private let value = NSTextField()
    private let slider: ReaderSlider
    private let custom = NSColorWell()
    private var swatches: [NSButton] = []
    var onChange: ((PDFMarkupStyle) -> Void)?

    init(text: Bool, style: PDFMarkupStyle) {
        self.style = style
        textMode = text
        slider = text
            ? ReaderSlider("pdfTextSize", value: style.font.pointSize, range: 6...72, tickInterval: 6)
            : ReaderSlider("pdfStrokeWidth", value: style.lineWidth, range: 0.5...8.5, tickInterval: 1)
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 264, height: text ? 124 : 88)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: CGRect(origin: .zero, size: preferredContentSize))
        view.wantsLayer = true
        if textMode {
            let manager = NSFontManager.shared
            let family = style.font.familyName
            for name in manager.availableFontFamilies.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                let item = NSMenuItem(title: manager.localizedName(forFamily: name, face: nil), action: nil, keyEquivalent: "")
                item.representedObject = name
                font.menu?.addItem(item)
                if name == family { font.select(item) }
            }
            font.frame = CGRect(x: 11, y: 83, width: 242, height: 30)
            font.identifier = .init("pdfFont")
            font.setAccessibilityLabel(L10n.text("Font", "字体"))
            font.target = self
            font.action = #selector(chooseFont)
            view.addSubview(font)
        }
        let label = NSTextField(labelWithString: textMode ? L10n.text("Size", "字号") : L10n.text("Width", "线宽"))
        label.font = .systemFont(ofSize: 12)
        label.frame = CGRect(x: 13, y: 55, width: 44, height: 17)
        view.addSubview(label)
        slider.setAccessibilityLabel(label.stringValue)
        slider.frame = CGRect(x: 54, y: 50, width: 143, height: 24)
        slider.isContinuous = false
        slider.target = self
        slider.action = #selector(changeSize(_:))
        view.addSubview(slider)
        value.identifier = .init("pdfStyleValue")
        value.setAccessibilityLabel(label.stringValue)
        value.alignment = .center
        value.controlSize = .small
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        value.frame = CGRect(x: 205, y: 52, width: 45, height: 22)
        value.target = self
        value.action = #selector(changeSize(_:))
        value.cell?.sendsActionOnEndEditing = true
        view.addSubview(value)

        let names = [L10n.text("Black", "墨黑"), L10n.text("Blue", "蓝色"), L10n.text("Green", "绿色"),
                     L10n.text("Purple", "紫色"), L10n.text("Red", "红色"), L10n.text("Orange", "橙色"),
                     L10n.text("White", "白色")]
        for (i, color) in PDFMarkupStyle.colors.enumerated() {
            let button = ReaderCardButton()
            button.identifier = .init("pdfColor\(i)")
            button.tag = i
            button.imagePosition = .imageOnly
            button.image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
                let disk = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                color.setFill()
                disk.fill()
                NSColor.gray.withAlphaComponent(0.4).setStroke()
                disk.lineWidth = 0.6
                disk.stroke()
                return true
            }
            button.frame = CGRect(x: 11 + i * 31, y: 12, width: 26, height: 26)
            button.target = self
            button.action = #selector(chooseColor(_:))
            button.toolTip = names[i]
            button.setAccessibilityLabel(names[i])
            button.wantsLayer = true
            button.layer?.cornerRadius = 13
            swatches.append(button)
            view.addSubview(button)
        }
        custom.colorWellStyle = .minimal
        custom.frame = CGRect(x: 230, y: 15, width: 20, height: 20)
        custom.target = self
        custom.action = #selector(chooseColor(_:))
        custom.isContinuous = false
        custom.toolTip = L10n.text("Custom Color", "自定义颜色")
        view.addSubview(custom)
        syncControls()
    }

    func refresh(usesGlass: Bool) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let background = NightModeStyle.readerBackdropColor
            let dark = ThemeHexColor(color: background)!.components.luminance <= 0.179
            let matches = dark == (view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            view.layer?.backgroundColor = background.withAlphaComponent(usesGlass && matches ? 0.32 : 1).cgColor
            SettingsChrome.apply(to: view)
            for button in swatches { button.layer?.borderColor = NightModeStyle.primaryTextColor.cgColor }
        }
    }

    override func viewWillDisappear() {
        if custom.isActive { custom.deactivate() }
        super.viewWillDisappear()
    }

    func showFittedFont(_ font: NSFont) {
        style.font = font
        syncControls()
    }

    private func syncControls() {
        let number = textMode ? style.font.pointSize : style.lineWidth
        slider.doubleValue = number
        value.stringValue = Double(number).formatted(.number.precision(.fractionLength(0...1)))
        custom.color = style.color
        for button in swatches {
            let selected = ThemeHexColor(color: style.color) == ThemeHexColor(color: PDFMarkupStyle.colors[button.tag])
            button.layer?.borderWidth = selected ? 1.4 : 0
            button.setAccessibilityValue(selected)
        }
    }

    @objc private func chooseFont() {
        guard let family = font.selectedItem?.representedObject as? String else { return }
        style.font = NSFontManager.shared.convert(style.font, toFamily: family)
        onChange?(style)
    }

    @objc private func chooseColor(_ sender: NSControl) {
        let color = sender === custom ? custom.color : PDFMarkupStyle.colors[sender.tag]
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        style.color = rgb.withAlphaComponent(1)
        syncControls()
        onChange?(style)
    }

    @objc private func changeSize(_ sender: NSControl) {
        let n = sender === slider ? slider.doubleValue : (try? Double(value.stringValue, format: .number)) ?? 0
        defer { syncControls() }
        guard n.isFinite, n > 0 else { return }
        if textMode {
            let newSize = min(144, max(6, n.rounded()))
            guard newSize != style.font.pointSize else { return }
            style.setSize(newSize)
        } else {
            let newWidth = min(8.5, max(0.5, (n * 2).rounded() / 2))
            guard newWidth != style.lineWidth else { return }
            style.lineWidth = newWidth
        }
        onChange?(style)
    }
}
