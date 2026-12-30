import AppKit
import QuartzCore

private final class UpdateSurfaceView: GlassSurfaceView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

/// Minimal text or soft-fill action button without heavy borders or icons.
private final class UpdateActionButton: NSButton {
    var isPrimary = false { didSet { if oldValue != isPrimary { applyAppearance() } } }
    private var hovered = false { didSet { if oldValue != hovered { applyAppearance() } } }
    private var hoverTracking: NSTrackingArea?
    private var baseColor: NSColor = .labelColor
    private var hoverColor: NSColor = .labelColor
    private var fillInk: NSColor = .labelColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        focusRingType = .none
        refusesFirstResponder = true
        font = .systemFont(ofSize: 12, weight: .regular)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return isPrimary
            ? NSSize(width: ceil(size.width) + 20, height: 26)
            : NSSize(width: ceil(size.width) + 6, height: 24)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .inVisibleRect, .activeInActiveApp],
            owner: self,
            userInfo: nil
        )
        hoverTracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidHide() { super.viewDidHide(); hovered = false }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }

    func configure(title: String, primary: Bool) {
        self.title = title
        self.isPrimary = primary
        font = .systemFont(ofSize: 12, weight: primary ? .medium : .regular)
        setAccessibilityLabel(title)
        invalidateIntrinsicContentSize()
        applyAppearance()
    }

    func setColors(base: NSColor, hover: NSColor, fillInk: NSColor) {
        baseColor = base
        hoverColor = hover
        self.fillInk = fillInk
        applyAppearance()
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPrimary {
            let alpha: CGFloat = isHighlighted ? 0.20 : (hovered ? 0.15 : 0.095)
            fillInk.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        super.draw(dirtyRect)
    }

    private func applyAppearance() {
        let color = (hovered || isHighlighted) ? hoverColor : baseColor
        contentTintColor = color
        if !title.isEmpty {
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: isPrimary ? .medium : .regular),
                .foregroundColor: color,
            ])
        }
        needsDisplay = true
    }
}

/// Minimal flat progress bar matching Serein's monochrome theme palette.
private final class UpdateProgressBar: NSView {
    var fraction: Double? {
        didSet {
            guard oldValue != fraction else { return }
            updateAnimation()
            needsDisplay = true
        }
    }

    private let fillLayer = CALayer()
    private var isAnimatingIndeterminate = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 1.25
        layer?.masksToBounds = true
        fillLayer.cornerRadius = 1.25
        layer?.addSublayer(fillLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 2.5) }

    override func layout() {
        super.layout()
        updateBarGeometry()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopIndeterminate()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateAnimation()
    }

    func refreshTheme() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NightModeStyle.primaryTextColor
            layer?.backgroundColor = ink.withAlphaComponent(0.11).cgColor
            fillLayer.backgroundColor = ink.withAlphaComponent(0.76).cgColor
        }
    }

    private func updateAnimation() {
        if fraction == nil, !isHidden {
            startIndeterminate()
        } else {
            stopIndeterminate()
            updateBarGeometry()
        }
    }

    private func updateBarGeometry() {
        guard !isAnimatingIndeterminate else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clamped = max(0, min(1, fraction ?? 0))
        fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * clamped, height: bounds.height)
        CATransaction.commit()
    }

    private func startIndeterminate() {
        guard !isAnimatingIndeterminate else { return }
        isAnimatingIndeterminate = true
        let width = max(60, bounds.width * 0.32)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = CGRect(x: -width, y: 0, width: width, height: bounds.height)
        CATransaction.commit()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            fillLayer.frame = CGRect(x: bounds.width * 0.25, y: 0, width: bounds.width * 0.5, height: bounds.height)
            return
        }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -width / 2
        sweep.toValue = bounds.width + width / 2
        sweep.duration = 1.25
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fillLayer.add(sweep, forKey: "indeterminate")
    }

    private func stopIndeterminate() {
        guard isAnimatingIndeterminate else { return }
        isAnimatingIndeterminate = false
        fillLayer.removeAnimation(forKey: "indeterminate")
    }
}

final class AppUpdateWindowController: NSWindowController, NSWindowDelegate {
    enum State: Equatable {
        case checking
        case checkFailed(String)
        case available(AppUpdateService.ReleaseInfo)
        case current(AppUpdateService.ReleaseInfo)
        case downloading(AppUpdateService.ReleaseInfo)
        case ready(AppUpdateService.ReleaseInfo)
        case failed(AppUpdateService.ReleaseInfo, String)

        var release: AppUpdateService.ReleaseInfo? {
            switch self {
            case .checking, .checkFailed: nil
            case .available(let r), .current(let r), .downloading(let r), .ready(let r), .failed(let r, _): r
            }
        }
    }

    private static let panelWidth: CGFloat = 388
    private static let maxNotesHeight: CGFloat = 224

    private let currentVersion: String
    private let surface = UpdateSurfaceView()
    private let heading = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let closeButton = ReaderCardButton()

    private let checkingRow = NSStackView()
    private let spinner = NSProgressIndicator()
    private let checkingLabel = NSTextField(labelWithString: "")

    private let noticeContainer = NSView()
    private let noticeBar = NSView()
    private let noticeTitle = NSTextField(labelWithString: "")
    private let noticeBody = NSTextField(wrappingLabelWithString: "")

    private let notesScroll = NSScrollView()
    private let notesDocument = SettingsContentView()
    private let notesStack = NSStackView()
    private var notesHeightConstraint: NSLayoutConstraint!

    private let statusArea = NSStackView()
    private let progressLabel = NSTextField(labelWithString: "")
    private let progressBar = UpdateProgressBar()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    private let leadingAction = UpdateActionButton()
    private let secondaryButton = UpdateActionButton()
    private let primaryButton = UpdateActionButton()
    private let rootStack = NSStackView()

    private(set) var state: State
    private var renderedNotesKey: String?
    private var lastProgressFraction: Double?
    private var hasPositioned = false

    var onRetryCheck: (() -> Void)?
    var onDownload: (() -> Void)?
    var onCancelDownload: (() -> Void)?
    var onSkipVersion: (() -> Void)?
    var onDiscardDownload: (() -> Void)?
    var onRestart: (() -> Void)?
    var onOpenReleasePage: ((AppUpdateService.ReleaseInfo) -> Void)?
    var onClose: (() -> Void)?

    init(currentVersion: String, initialState: State) {
        self.currentVersion = currentVersion
        self.state = initialState
        let panel = CompactPalettePanel(
            size: NSSize(width: Self.panelWidth, height: 180),
            title: L10n.text("Software Update", "软件更新"),
            surface: surface
        )
        panel.level = .normal
        panel.isFloatingPanel = false
        super.init(window: panel)
        panel.delegate = self
        panel.onKeyEvent = { [weak self] event in
            self?.handleKeyEvent(event) ?? false
        }
        surface.onAppearanceChange = { [weak self] in
            self?.applyColors()
        }
        buildContent()
        show(initialState)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present(relativeTo parentWindow: NSWindow?, makeKey: Bool, appearance: NSAppearance?, usesGlass: Bool) {
        refreshTheme(appearance: appearance, usesGlass: usesGlass)
        resizeToFitContent()
        if !hasPositioned {
            (window as? CompactPalettePanel)?.position(relativeTo: parentWindow, topOffset: 72)
            hasPositioned = true
        }
        if makeKey {
            showWindow(nil)
            window?.makeKeyAndOrderFront(nil)
        } else {
            window?.orderFront(nil)
        }
    }

    func refreshTheme(appearance: NSAppearance?, usesGlass: Bool) {
        guard let panel = window as? CompactPalettePanel else { return }
        if panel.appearance?.name != appearance?.name {
            panel.appearance = appearance
        }
        panel.usesGlass = usesGlass
        panel.refreshSurface()
        applyColors()
    }

    func refreshLanguage() {
        window?.title = L10n.text("Software Update", "软件更新")
        renderedNotesKey = nil
        let savedFraction = lastProgressFraction
        show(state)
        if case .downloading = state, let savedFraction {
            updateProgress(savedFraction)
        }
    }

    func show(_ newState: State) {
        state = newState
        if case .downloading = newState {
            lastProgressFraction = nil
            progressBar.fraction = nil
        } else {
            lastProgressFraction = nil
        }

        let release = newState.release
        let sizeText = release?.size.map { " · " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""

        // Single-line compact header
        switch newState {
        case .checking:
            heading.stringValue = L10n.text("Checking for Updates", "检查更新")
            metaLabel.stringValue = currentVersion
        case .checkFailed:
            heading.stringValue = L10n.text("Update Check Failed", "检查更新失败")
            metaLabel.stringValue = currentVersion
        case .available(let info):
            heading.stringValue = "Serein \(info.version)"
            metaLabel.stringValue = "\(currentVersion) → \(info.version)\(sizeText)"
        case .current(let info):
            heading.stringValue = L10n.text("Up to Date", "已是最新版本")
            metaLabel.stringValue = info.version
        case .downloading(let info):
            heading.stringValue = "Serein \(info.version)"
            metaLabel.stringValue = L10n.text("Updating", "更新中") + sizeText
        case .ready(let info):
            heading.stringValue = "Serein \(info.version)"
            metaLabel.stringValue = L10n.text("Ready to install", "已就绪")
        case .failed(let info, _):
            heading.stringValue = L10n.text("Download Failed", "下载失败")
            metaLabel.stringValue = info.version
        }

        let isChecking = (newState == .checking)
        checkingRow.isHidden = !isChecking
        if isChecking {
            checkingLabel.stringValue = L10n.text("Connecting to GitHub…", "正在连接 GitHub…")
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }

        if let release {
            populateNotesIfNeeded(for: release)
        } else {
            noticeContainer.isHidden = true
            notesScroll.isHidden = true
        }

        errorLabel.isHidden = true
        progressLabel.isHidden = true
        progressBar.isHidden = true
        switch newState {
        case .checkFailed(let reason), .failed(_, let reason):
            errorLabel.stringValue = reason
            errorLabel.toolTip = reason
            errorLabel.isHidden = false
            statusArea.isHidden = false
        case .downloading:
            progressLabel.stringValue = L10n.text("Preparing download…", "正在准备下载…")
            progressLabel.isHidden = false
            progressBar.isHidden = false
            progressBar.fraction = nil
            statusArea.isHidden = false
        default:
            statusArea.isHidden = true
        }

        leadingAction.isHidden = true
        secondaryButton.isHidden = true
        primaryButton.isHidden = true

        switch newState {
        case .checking:
            secondaryButton.configure(title: L10n.text("Cancel", "取消"), primary: false)
            secondaryButton.isHidden = false
        case .checkFailed:
            secondaryButton.configure(title: L10n.text("Close", "关闭"), primary: false)
            primaryButton.configure(title: L10n.text("Retry", "重试"), primary: true)
            secondaryButton.isHidden = false
            primaryButton.isHidden = false
        case .current:
            leadingAction.configure(title: L10n.text("Release Notes", "发布说明"), primary: false)
            primaryButton.configure(title: L10n.text("Done", "完成"), primary: true)
            leadingAction.isHidden = false
            primaryButton.isHidden = false
        case .available:
            leadingAction.configure(title: L10n.text("Release Notes", "发布说明"), primary: false)
            secondaryButton.configure(title: L10n.text("Skip", "跳过此版"), primary: false)
            primaryButton.configure(title: L10n.text("Download", "下载更新"), primary: true)
            leadingAction.isHidden = false
            secondaryButton.isHidden = false
            primaryButton.isHidden = false
        case .downloading:
            leadingAction.configure(title: L10n.text("Release Notes", "发布说明"), primary: false)
            secondaryButton.configure(title: L10n.text("Cancel", "取消下载"), primary: false)
            leadingAction.isHidden = false
            secondaryButton.isHidden = false
        case .ready:
            leadingAction.configure(title: L10n.text("Discard", "放弃更新"), primary: false)
            secondaryButton.configure(title: L10n.text("Later", "稍后"), primary: false)
            primaryButton.configure(title: L10n.text("Install & Restart", "安装并重启"), primary: true)
            leadingAction.isHidden = false
            secondaryButton.isHidden = false
            primaryButton.isHidden = false
        case .failed:
            leadingAction.configure(title: L10n.text("Release Notes", "发布说明"), primary: false)
            secondaryButton.configure(title: L10n.text("Close", "关闭"), primary: false)
            primaryButton.configure(title: L10n.text("Retry", "重试"), primary: true)
            leadingAction.isHidden = false
            secondaryButton.isHidden = false
            primaryButton.isHidden = false
        }

        applyColors()
        resizeToFitContent()
    }

    func updateProgress(_ fraction: Double) {
        guard case .downloading = state else { return }
        let clamped = max(0, min(1, fraction))
        if let lastProgressFraction, clamped < lastProgressFraction { return }
        lastProgressFraction = clamped
        progressBar.fraction = clamped
        let percent = Int((clamped * 100).rounded())
        progressLabel.stringValue = clamped >= 1
            ? L10n.text("Verifying package…", "正在校验安装包…")
            : L10n.text("Downloading… \(percent)%", "正在下载… \(percent)%")
    }

    // MARK: - Build UI

    private func buildContent() {
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentHuggingPriority(.required, for: .horizontal)
        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.text("Close", "关闭"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        closeButton.target = self
        closeButton.action = #selector(closePanel)
        closeButton.setAccessibilityLabel(L10n.text("Close", "关闭"))

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleRow = NSStackView(views: [heading, metaLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 8

        let header = NSStackView(views: [titleRow, headerSpacer, closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8

        spinner.style = .spinning
        spinner.controlSize = .small
        checkingLabel.font = .systemFont(ofSize: 12.5)
        checkingRow.orientation = .horizontal
        checkingRow.alignment = .centerY
        checkingRow.spacing = 8
        checkingRow.addArrangedSubview(spinner)
        checkingRow.addArrangedSubview(checkingLabel)

        // Quiet left-bar upgrade notice
        noticeBar.wantsLayer = true
        noticeBar.layer?.cornerRadius = 1
        noticeBar.translatesAutoresizingMaskIntoConstraints = false
        noticeTitle.font = .systemFont(ofSize: 11.5, weight: .semibold)
        noticeBody.font = .systemFont(ofSize: 12)
        noticeBody.setContentCompressionResistancePriority(.required, for: .vertical)
        let noticeTextStack = NSStackView(views: [noticeTitle, noticeBody])
        noticeTextStack.orientation = .vertical
        noticeTextStack.alignment = .leading
        noticeTextStack.spacing = 2
        noticeTextStack.translatesAutoresizingMaskIntoConstraints = false
        noticeContainer.addSubview(noticeBar)
        noticeContainer.addSubview(noticeTextStack)
        noticeBody.widthAnchor.constraint(equalTo: noticeTextStack.widthAnchor).isActive = true
        NSLayoutConstraint.activate([
            noticeBar.leadingAnchor.constraint(equalTo: noticeContainer.leadingAnchor),
            noticeBar.topAnchor.constraint(equalTo: noticeContainer.topAnchor, constant: 2),
            noticeBar.bottomAnchor.constraint(equalTo: noticeContainer.bottomAnchor, constant: -2),
            noticeBar.widthAnchor.constraint(equalToConstant: 2),
            noticeTextStack.leadingAnchor.constraint(equalTo: noticeBar.trailingAnchor, constant: 10),
            noticeTextStack.trailingAnchor.constraint(equalTo: noticeContainer.trailingAnchor),
            noticeTextStack.topAnchor.constraint(equalTo: noticeContainer.topAnchor),
            noticeTextStack.bottomAnchor.constraint(equalTo: noticeContainer.bottomAnchor),
        ])

        SettingsForm.configureVerticalScrollView(notesScroll, document: notesDocument)
        notesScroll.scrollerStyle = .overlay
        notesStack.orientation = .vertical
        notesStack.alignment = .leading
        notesStack.spacing = 9
        notesStack.translatesAutoresizingMaskIntoConstraints = false
        notesDocument.addSubview(notesStack)
        NSLayoutConstraint.activate([
            notesStack.topAnchor.constraint(equalTo: notesDocument.topAnchor),
            notesStack.bottomAnchor.constraint(equalTo: notesDocument.bottomAnchor, constant: -2),
            notesStack.leadingAnchor.constraint(equalTo: notesDocument.leadingAnchor),
            notesStack.trailingAnchor.constraint(equalTo: notesDocument.trailingAnchor, constant: -6),
        ])
        notesHeightConstraint = notesScroll.heightAnchor.constraint(equalToConstant: 0)
        notesHeightConstraint.isActive = true

        progressLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        statusArea.orientation = .vertical
        statusArea.alignment = .leading
        statusArea.spacing = 6
        statusArea.detachesHiddenViews = true
        statusArea.addArrangedSubview(progressLabel)
        statusArea.addArrangedSubview(progressBar)
        statusArea.addArrangedSubview(errorLabel)
        progressBar.widthAnchor.constraint(equalTo: statusArea.widthAnchor).isActive = true
        errorLabel.widthAnchor.constraint(equalTo: statusArea.widthAnchor).isActive = true

        leadingAction.target = self
        leadingAction.action = #selector(handleLeadingAction)
        secondaryButton.target = self
        secondaryButton.action = #selector(handleSecondaryAction)
        primaryButton.identifier = .init("updateAction")
        primaryButton.target = self
        primaryButton.action = #selector(handlePrimaryAction)

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let footer = NSStackView(views: [leadingAction, footerSpacer, secondaryButton, primaryButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 12
        footer.detachesHiddenViews = true

        // Unified divider-free vertical stack
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.detachesHiddenViews = true
        rootStack.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 16)
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        for view in [header, checkingRow, noticeContainer, notesScroll, statusArea, footer] as [NSView] {
            rootStack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -34).isActive = true
        }
        rootStack.setCustomSpacing(14, after: notesScroll)
        rootStack.setCustomSpacing(14, after: statusArea)

        surface.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: surface.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
        ])
    }

    private func populateNotesIfNeeded(for release: AppUpdateService.ReleaseInfo) {
        let key = release.body + "\0" + L10n.text("en", "zh")
        guard renderedNotesKey != key else {
            notesScroll.isHidden = notesStack.arrangedSubviews.isEmpty
            return
        }
        renderedNotesKey = key

        let parsed = ReleaseNotes(body: release.body)
        if let notice = parsed.notice, !notice.isEmpty {
            noticeTitle.stringValue = L10n.text("Before updating", "更新前请注意")
            noticeBody.stringValue = notice
            noticeContainer.isHidden = false
        } else {
            noticeContainer.isHidden = true
        }

        notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in parsed.items {
            let entry = NSStackView()
            entry.orientation = .vertical
            entry.alignment = .leading
            entry.spacing = 2
            if !item.title.isEmpty {
                let titleLabel = NSTextField(wrappingLabelWithString: item.title)
                titleLabel.identifier = .init("noteTitle")
                titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
                titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
                entry.addArrangedSubview(titleLabel)
                titleLabel.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            }
            if !item.instruction.isEmpty {
                let bodyLabel = NSTextField(wrappingLabelWithString: item.instruction)
                bodyLabel.identifier = .init(item.title.isEmpty ? "notePlain" : "noteBody")
                bodyLabel.setContentCompressionResistancePriority(.required, for: .vertical)
                bodyLabel.cell?.representedObject = item.spans
                entry.addArrangedSubview(bodyLabel)
                bodyLabel.widthAnchor.constraint(equalTo: entry.widthAnchor).isActive = true
            }
            notesStack.addArrangedSubview(entry)
            entry.widthAnchor.constraint(equalTo: notesStack.widthAnchor).isActive = true
        }

        notesScroll.isHidden = parsed.items.isEmpty
    }

    private func applyColors() {
        surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            let primary = NightModeStyle.primaryTextColor
            let secondary = NightModeStyle.secondaryTextColor
            let backdrop = ThemeHexColor(color: NightModeStyle.readerBackdropColor)
            let isDark = (backdrop?.components.luminance ?? 0) <= 0.179

            heading.textColor = primary
            metaLabel.textColor = secondary

            checkingLabel.textColor = secondary
            let nativeAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            if spinner.appearance?.name != nativeAppearance?.name { spinner.appearance = nativeAppearance }

            noticeBar.layer?.backgroundColor = primary.withAlphaComponent(0.30).cgColor
            noticeTitle.textColor = primary
            noticeBody.textColor = secondary

            notesScroll.verticalScroller?.knobStyle = isDark ? .light : .dark

            for case let entry as NSStackView in notesStack.arrangedSubviews {
                for case let label as NSTextField in entry.arrangedSubviews {
                    switch label.identifier?.rawValue {
                    case "noteTitle":
                        label.textColor = primary
                    case "noteBody":
                        if let spans = label.cell?.representedObject as? [ReleaseNotes.Span] {
                            label.attributedStringValue = attributedSpans(spans, baseColor: secondary, codeColor: primary)
                        } else {
                            label.textColor = secondary
                        }
                    default:
                        if let spans = label.cell?.representedObject as? [ReleaseNotes.Span] {
                            label.attributedStringValue = attributedSpans(spans, baseColor: primary, codeColor: primary)
                        } else {
                            label.textColor = primary
                        }
                    }
                }
            }

            progressLabel.textColor = secondary
            progressBar.refreshTheme()

            let errorRed = NSColor.systemRed.usingColorSpace(.sRGB)!
            errorLabel.textColor = errorRed.blended(withFraction: isDark ? 0.25 : 0.15, of: primary.withAlphaComponent(1)) ?? errorRed

            closeButton.contentTintColor = secondary
            closeButton.needsDisplay = true
            leadingAction.setColors(base: secondary.withAlphaComponent(0.75), hover: primary, fillInk: primary)
            secondaryButton.setColors(base: secondary.withAlphaComponent(0.82), hover: primary, fillInk: primary)
            primaryButton.setColors(base: primary.withAlphaComponent(0.95), hover: primary, fillInk: primary)
        }
    }

    private func attributedSpans(_ spans: [ReleaseNotes.Span], baseColor: NSColor, codeColor: NSColor) -> NSAttributedString {
        let regularFont = NSFont.systemFont(ofSize: 12, weight: .regular)
        let codeFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        let output = NSMutableAttributedString()
        for span in spans {
            output.append(NSAttributedString(string: span.text, attributes: [
                .font: span.isCode ? codeFont : regularFont,
                .foregroundColor: span.isCode ? codeColor : baseColor,
            ]))
        }
        return output
    }

    private func resizeToFitContent() {
        guard let window else { return }
        if !notesScroll.isHidden {
            let contentWidth = Self.panelWidth - 34
            notesDocument.frame = NSRect(x: 0, y: 0, width: contentWidth, height: 1000)
            notesDocument.layoutSubtreeIfNeeded()
            let fittingNotes = ceil(notesStack.fittingSize.height) + 2
            notesHeightConstraint.constant = min(Self.maxNotesHeight, max(20, fittingNotes))
        } else {
            notesHeightConstraint.constant = 0
        }

        surface.layoutSubtreeIfNeeded()
        let desiredHeight = ceil(rootStack.fittingSize.height)
        let targetHeight = max(108, min(440, desiredHeight))
        var frame = window.frame
        let delta = targetHeight - frame.height
        guard abs(delta) > 0.5 || abs(frame.width - Self.panelWidth) > 0.5 else { return }
        frame.origin.y -= delta
        frame.size = NSSize(width: Self.panelWidth, height: targetHeight)
        window.setFrame(frame, display: true)
    }

    // MARK: - Actions

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        switch event.keyCode {
        case 53: // Esc
            close()
            return true
        case 36, 76: // Return / Enter
            guard !primaryButton.isHidden, primaryButton.isEnabled else { return false }
            handlePrimaryAction()
            return true
        default:
            return false
        }
    }

    @objc private func closePanel() { close() }

    @objc private func handleLeadingAction() {
        switch state {
        case .ready:
            onDiscardDownload?()
        default:
            if let release = state.release { onOpenReleasePage?(release) }
        }
    }

    @objc private func handleSecondaryAction() {
        switch state {
        case .checking:
            close()
        case .available:
            onSkipVersion?()
        case .downloading:
            onCancelDownload?()
        case .ready, .checkFailed, .failed, .current:
            close()
        }
    }

    @objc private func handlePrimaryAction() {
        switch state {
        case .checkFailed:
            onRetryCheck?()
        case .current:
            close()
        case .available, .failed:
            onDownload?()
        case .ready:
            onRestart?()
        case .checking, .downloading:
            break
        }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}
