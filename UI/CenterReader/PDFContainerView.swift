import AppKit

final class PDFContainerView: NSView {
    let readingFocusOverlay = ReadingFocusOverlayView()
    let presentationOverlay = PresentationAnnotationOverlayView()
    let statusBar = NSStackView()
    private lazy var statusTrailing = statusBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
    let panLockIndicator = NSImageView()
    private let divider = NSView()
    private let paneDivider = NSView()
    private let paneLabel = PaneNumberLabel(labelWithString: "")
    private var isGlobalLock = false
    let pageCounterView = ReaderPageCounterView()
    let areaSelectionOverlay = ReaderAreaSelectionView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // The parent refresh runs before this child inherits its new appearance.
        setNightModeEnabled(effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    func embedPDFView(_ view: NSView) {
        addSubview(view)
        readingFocusOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(readingFocusOverlay)
        NSLayoutConstraint.activate([
            readingFocusOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            readingFocusOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            readingFocusOverlay.topAnchor.constraint(equalTo: topAnchor),
            readingFocusOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        presentationOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(presentationOverlay)
        NSLayoutConstraint.activate([
            presentationOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            presentationOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            presentationOverlay.topAnchor.constraint(equalTo: topAnchor),
            presentationOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        configureStatusBar()
        areaSelectionOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(areaSelectionOverlay)
        NSLayoutConstraint.activate([
            areaSelectionOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            areaSelectionOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            areaSelectionOverlay.topAnchor.constraint(equalTo: topAnchor),
            areaSelectionOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        (view as? ReaderPDFView)?.areaSelectionOverlay = areaSelectionOverlay
    }

    private func configureStatusBar() {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.orientation = .horizontal
        statusBar.alignment = .centerY
        statusBar.spacing = 0
        statusBar.wantsLayer = true
        statusBar.layer?.cornerCurve = .continuous
        statusBar.layer?.cornerRadius = 8
        statusBar.layer?.borderWidth = 0.5
        statusBar.isHidden = true
        panLockIndicator.identifier = .init("panLockIndicator")
        panLockIndicator.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        panLockIndicator.isHidden = true
        divider.wantsLayer = true
        divider.isHidden = true
        divider.setAccessibilityElement(false)
        paneDivider.wantsLayer = true
        paneDivider.isHidden = true
        paneDivider.setAccessibilityElement(false)
        paneLabel.isHidden = true
        for item in [panLockIndicator, divider, pageCounterView, paneDivider, paneLabel] {
            statusBar.addArrangedSubview(item)
        }
        statusBar.setCustomSpacing(7, after: paneDivider)
        addSubview(statusBar)
        NSLayoutConstraint.activate([
            statusTrailing,
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            statusBar.heightAnchor.constraint(equalToConstant: 24),
            panLockIndicator.widthAnchor.constraint(equalToConstant: 24),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 12),
            paneDivider.widthAnchor.constraint(equalToConstant: 1),
            paneDivider.heightAnchor.constraint(equalToConstant: 12),
        ])
        refreshStatusColors()
    }

    func positionStatusBar(avoiding rail: NSRect) {
        let corner = NSRect(x: bounds.maxX - 48, y: bounds.minY + 8, width: 38, height: 24)
        let inset = corner.intersects(rail) ? bounds.maxX - rail.minX + 6 : 10
        if statusTrailing.constant != -inset { statusTrailing.constant = -inset }
    }

    func setPaneNumber(_ number: Int?, focused: Bool) {
        paneLabel.configure(number.map { [$0] } ?? [], focused: focused ? number : nil)
        paneDivider.isHidden = number == nil || pageCounterView.isHidden
        statusBar.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: number == nil ? 0 : 8)
    }

    func updatePanLock(locked: Bool, global: Bool) {
        divider.isHidden = !locked || pageCounterView.isHidden
        panLockIndicator.isHidden = !locked
        guard locked, panLockIndicator.image == nil || isGlobalLock != global else { return }
        isGlobalLock = global
        panLockIndicator.image = NSImage(systemSymbolName: global ? "lock.fill" : "lock", accessibilityDescription: nil)
        refreshStatusLanguage()
    }

    func refreshStatusLanguage() {
        pageCounterView.refreshLanguage()
        panLockIndicator.setAccessibilityLabel(isGlobalLock ? L10n.text("Global Lock", "全局锁定") : L10n.text("Locked", "已锁定"))
    }

    private func refreshStatusColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusBar.layer?.backgroundColor = NightModeStyle.readerBackdropColor.withAlphaComponent(0.92).cgColor
            statusBar.layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.10).cgColor
            divider.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.16).cgColor
            paneDivider.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.16).cgColor
            panLockIndicator.contentTintColor = NightModeStyle.secondaryTextColor
        }
        paneLabel.refreshColors()
        pageCounterView.refreshThemeAppearance()
    }

    func setReadingFocusEnabled(_ isEnabled: Bool) {
        readingFocusOverlay.setFocusEnabled(isEnabled)
    }

    func setReadingFocusSettings(_ settings: ReadingFocusSettings) {
        readingFocusOverlay.setSettings(settings)
    }

    func setNightModeEnabled(_ isEnabled: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let backgroundColor = NightModeStyle.readerBackdropColor
            layer?.backgroundColor = backgroundColor.cgColor
        }
        readingFocusOverlay.setNightModeEnabled(isEnabled)
        refreshStatusColors()
        areaSelectionOverlay.refreshThemeAppearance()
    }
}
