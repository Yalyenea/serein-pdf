import AppKit

final class AppUpdateWindowController: NSWindowController, NSWindowDelegate {
    enum State: Equatable {
        case available, current, downloading, ready, failed(String)
    }

    private let release: AppUpdateService.ReleaseInfo
    private let currentVersion: String
    private let heading = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let notesTitle = NSTextField(labelWithString: "")
    private let notes = NSStackView()
    private let progress = NSProgressIndicator()
    private let details = NSButton()
    private let primary = NSButton()
    private let secondary = NSButton()
    private let error = NSTextField(wrappingLabelWithString: "")
    private(set) var state: State
    var onDownload: (() -> Void)?
    var onRestart: (() -> Void)?
    var onClose: (() -> Void)?

    init(release: AppUpdateService.ReleaseInfo, currentVersion: String, isAvailable: Bool) {
        self.release = release
        self.currentVersion = currentVersion
        state = isAvailable ? .available : .current
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 418),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        buildContent(window.contentView!)
        refreshLanguage()
        window.layoutIfNeeded()
        let height = min(418, max(250, ceil(notes.frame.height) + 204))
        window.setContentSize(NSSize(width: 490, height: height))
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildContent(_ root: NSView) {
        heading.font = .systemFont(ofSize: 21, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 13)
        SettingsChrome.setTextStyle(.secondary, for: subtitle)
        notesTitle.font = .systemFont(ofSize: 12, weight: .medium)
        SettingsChrome.setTextStyle(.secondary, for: notesTitle)
        SettingsChrome.setTextStyle(.error, for: error)
        error.font = .systemFont(ofSize: 12)
        error.maximumNumberOfLines = 3
        let document = SettingsContentView()
        let scroll = NSScrollView()
        SettingsForm.configureVerticalScrollView(scroll, document: document)
        notes.orientation = .vertical
        notes.alignment = .leading
        notes.spacing = 15
        notes.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(notes)
        NSLayoutConstraint.activate([
            notes.topAnchor.constraint(equalTo: document.topAnchor),
            notes.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -6),
            notes.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            notes.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -10),
        ])

        details.isBordered = false
        details.font = .systemFont(ofSize: 12)
        details.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        details.imagePosition = .imageTrailing
        details.target = self
        details.action = #selector(showRelease)
        primary.identifier = .init("updateAction")
        primary.target = self
        primary.action = #selector(accept)
        secondary.target = window
        secondary.action = #selector(NSWindow.performClose(_:))
        for button in [primary, secondary] { button.bezelStyle = .rounded }
        progress.style = .bar
        progress.controlSize = .small
        progress.isIndeterminate = false
        progress.maxValue = 1
        let controls = NSStackView(views: [details, NSView(), secondary, primary])
        controls.spacing = 10
        let stack = NSStackView(views: [heading, subtitle, notesTitle, scroll, error, progress, SettingsForm.divider(), controls])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(4, after: heading)
        stack.setCustomSpacing(22, after: subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -17),
        ])
    }

    func refreshLanguage() {
        window?.title = L10n.text("Software Update", "软件更新")
        details.title = L10n.text("Full release notes", "完整发布说明")
        notesTitle.stringValue = L10n.text("What’s new in \(release.version)", "\(release.version) 版亮点")
        notes.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let items = ReleaseNotes(body: release.body).items
        for item in items {
            if !item.title.isEmpty {
                let title = addLine(item.title, weight: .semibold)
                if !item.instruction.isEmpty { notes.setCustomSpacing(3, after: title) }
            }
            if !item.instruction.isEmpty {
                let body = addLine(item.instruction, weight: .regular)
                if !item.title.isEmpty { SettingsChrome.setTextStyle(.secondary, for: body) }
            }
        }
        if items.isEmpty {
            addLine(L10n.text("No release notes were provided.", "此版本未提供更新说明。"), weight: .regular)
        }
        let hadProgress = state == .downloading && !progress.isHidden
        show(state)
        if hadProgress { updateProgress(progress.doubleValue) }
    }

    @discardableResult
    private func addLine(_ value: String, weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: value)
        label.font = .systemFont(ofSize: 13, weight: weight)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        notes.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: notes.widthAnchor).isActive = true
        return label
    }

    func refreshTheme() {
        guard let root = window?.contentView else { return }
        root.wantsLayer = true
        root.effectiveAppearance.performAsCurrentDrawingAppearance {
            window?.backgroundColor = NightModeStyle.readerBackdropColor
            root.layer?.backgroundColor = NightModeStyle.readerBackdropColor.cgColor
        }
        SettingsChrome.apply(to: root)
    }

    func show(_ state: State) {
        self.state = state
        let size = release.size.map { "  ·  " + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
        heading.stringValue = "Serein \(release.version)"
        subtitle.stringValue = L10n.text("Installed version \(currentVersion)", "当前版本 \(currentVersion)") + size
        primary.isHidden = state == .downloading
        secondary.isHidden = state == .current
        secondary.keyEquivalent = "\u{1b}"
        secondary.title = L10n.text("Later", "稍后")
        error.isHidden = true
        progress.isHidden = true
        switch state {
        case .available:
            heading.stringValue = L10n.text("Serein \(release.version) is available", "Serein \(release.version) 已发布")
            primary.title = L10n.text("Download Update", "下载更新")
        case .current:
            heading.stringValue = L10n.text("You’re up to date", "已是最新版本")
            subtitle.stringValue = "Serein \(currentVersion)"
            primary.title = L10n.text("Done", "完成")
        case .downloading:
            subtitle.stringValue = L10n.text("Downloading…", "正在下载…") + size
            secondary.title = L10n.text("Cancel", "取消")
        case .ready:
            subtitle.stringValue = L10n.text("Ready to install. Serein will restart.", "更新已就绪，安装时将重新启动 Serein。")
            primary.title = L10n.text("Install and Restart", "安装并重启")
            secondary.title = L10n.text("Discard", "放弃更新")
        case .failed(let reason):
            error.stringValue = reason
            error.toolTip = reason
            error.isHidden = false
            primary.title = L10n.text("Retry", "重试")
        }
        window?.defaultButtonCell = state == .downloading ? nil : primary.cell as? NSButtonCell
        refreshTheme()
    }

    func updateProgress(_ fraction: Double) {
        guard state == .downloading else { return }
        if !progress.isHidden, fraction <= progress.doubleValue { return }
        progress.isHidden = false
        progress.doubleValue = fraction
        let percent = Int(fraction * 100)
        subtitle.stringValue = fraction == 1 ? L10n.text("Verifying…", "正在校验…")
            : L10n.text("Downloading… \(percent)%", "正在下载… \(percent)%")
    }

    @objc private func accept() {
        switch state {
        case .current: close()
        case .available, .failed: onDownload?()
        case .ready: onRestart?()
        case .downloading: break
        }
    }

    @objc private func showRelease() {
        let url = URL(string: "https://github.com/\(AppUpdateService.defaultOwner)/\(AppUpdateService.defaultRepo)/releases/tag")!
        NSWorkspace.shared.open(url.appendingPathComponent(release.tagName))
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}
