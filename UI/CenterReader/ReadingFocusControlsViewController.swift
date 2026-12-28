import AppKit

final class ReadingFocusControlsViewController: NSViewController {
    var onSettingsChanged: ((ReadingFocusSettings) -> Void)?
    var onResetToDefaults: (() -> Void)?
    var usesGlass = false

    private var settings: ReadingFocusSettings
    private var defaultSettings: ReadingFocusSettings
    private let titleLabel = NSTextField(labelWithString: "")
    private let scopeLabel = NSTextField(labelWithString: "")
    private let resetButton = NSButton()
    private let widthModeControl = NSSegmentedControl(labels: ["", "", ""], trackingMode: .selectOne,
                                                      target: nil, action: nil)
    private let widthLabel = NSTextField(labelWithString: "")
    private let heightLabel = NSTextField(labelWithString: "")
    private let widthValue = NSTextField(labelWithString: "")
    private let heightValue = NSTextField(labelWithString: "")
    private let widthSlider = ReaderSlider.readingFocusWidth()
    private let heightSlider = ReaderSlider.readingFocusHeight()

    init(settings: ReadingFocusSettings, defaultSettings: ReadingFocusSettings) {
        self.settings = settings
        self.defaultSettings = defaultSettings
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 292, height: 140)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let container = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        container.wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        scopeLabel.font = .systemFont(ofSize: 11)
        SettingsChrome.setTextStyle(.secondary, for: scopeLabel)
        resetButton.title = ""
        resetButton.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        resetButton.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        resetButton.imagePosition = .imageOnly
        resetButton.isBordered = false
        resetButton.target = self
        resetButton.action = #selector(resetToDefaults)
        let header = NSStackView(views: [titleLabel, scopeLabel, NSView(), resetButton])
        header.spacing = 7
        header.alignment = .centerY

        widthModeControl.identifier = .init("readingFocusWidthModeControl")
        widthModeControl.segmentDistribution = .fillEqually
        widthModeControl.controlSize = .small
        widthModeControl.target = self
        widthModeControl.action = #selector(controlChanged)
        let width = sliderRow(widthLabel, widthSlider, widthValue)
        let height = sliderRow(heightLabel, heightSlider, heightValue)
        for row in [header, widthModeControl, width, height] as [NSView] {
            row.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(row)
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14).isActive = true
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14).isActive = true
        }
        NSLayoutConstraint.activate([
            resetButton.widthAnchor.constraint(equalToConstant: 22),
            resetButton.heightAnchor.constraint(equalToConstant: 22),
            header.topAnchor.constraint(equalTo: container.topAnchor, constant: 9),
            widthModeControl.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            width.centerYAnchor.constraint(equalTo: container.bottomAnchor, constant: -55),
            height.centerYAnchor.constraint(equalTo: container.bottomAnchor, constant: -25),
        ])
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refreshChromeColors()
        refreshValues()
    }

    private func sliderRow(_ label: NSTextField, _ slider: NSSlider, _ value: NSTextField) -> NSStackView {
        label.font = .systemFont(ofSize: 12)
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        value.alignment = .right
        SettingsChrome.setTextStyle(.secondary, for: value)
        slider.target = self
        slider.action = #selector(controlChanged)
        let row = NSStackView(views: [label, slider, value])
        row.spacing = 9
        row.alignment = .centerY
        label.widthAnchor.constraint(equalToConstant: 42).isActive = true
        value.widthAnchor.constraint(equalToConstant: 43).isActive = true
        return row
    }

    func refreshChromeColors() {
        guard isViewLoaded else { return }
        titleLabel.stringValue = L10n.text("Reading Focus", "专注阅读")
        scopeLabel.stringValue = L10n.text("This window", "仅当前窗口")
        resetButton.toolTip = L10n.text("Restore defaults from Settings", "恢复设置中的默认值")
        resetButton.setAccessibilityLabel(resetButton.toolTip)
        widthModeControl.setLabel(L10n.text("Page", "整页"), forSegment: 0)
        widthModeControl.setLabel(L10n.text("Column", "单栏"), forSegment: 1)
        widthModeControl.setLabel(L10n.text("Custom", "自定义"), forSegment: 2)
        widthModeControl.setAccessibilityLabel(L10n.text("Width mode", "宽度模式"))
        widthLabel.stringValue = L10n.text("Width", "宽度")
        heightLabel.stringValue = L10n.text("Height", "高度")
        widthSlider.setAccessibilityLabel(widthLabel.stringValue)
        heightSlider.setAccessibilityLabel(heightLabel.stringValue)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            // NSPopover already provides the glass and its arrow. Tint it once.
            let background = NightModeStyle.readerBackdropColor
            let dark = ThemeHexColor(color: background)!.components.luminance <= 0.179
            let matches = dark == (view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            view.layer?.backgroundColor = background.withAlphaComponent(usesGlass && matches ? 0.32 : 1).cgColor
            SettingsChrome.apply(to: view)
        }
    }

    func apply(settings: ReadingFocusSettings, defaultSettings: ReadingFocusSettings) {
        self.settings = settings
        self.defaultSettings = defaultSettings
        if isViewLoaded { refreshValues() }
    }

    private func refreshValues() {
        widthModeControl.selectedSegment = ReadingFocusWidthMode.allCases.firstIndex(of: settings.widthMode)!
        let ratio: CGFloat = switch settings.widthMode {
        case .page: 1
        case .column: 0.5
        case .custom: settings.customWidthRatio
        }
        widthSlider.isEnabled = settings.widthMode == .custom
        widthSlider.doubleValue = Double(ratio)
        heightSlider.doubleValue = Double(settings.height)
        widthValue.stringValue = "\(Int((ratio * 100).rounded()))%"
        heightValue.stringValue = "\(Int(settings.height.rounded())) pt"
        widthSlider.setAccessibilityValueDescription(widthValue.stringValue)
        heightSlider.setAccessibilityValueDescription(heightValue.stringValue)
        resetButton.isEnabled = settings != defaultSettings
    }

    @objc private func controlChanged(_ sender: NSControl) {
        if sender === widthModeControl {
            settings.widthMode = ReadingFocusWidthMode.allCases[widthModeControl.selectedSegment]
        } else if sender === widthSlider {
            settings.customWidthRatio = CGFloat(widthSlider.doubleValue)
        } else {
            settings.height = CGFloat(heightSlider.doubleValue.rounded())
        }
        refreshValues()
        onSettingsChanged?(settings)
    }

    @objc private func resetToDefaults() { onResetToDefaults?() }
}
