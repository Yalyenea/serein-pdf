import AppKit

/// Transparent full-bar drag catcher placed over a split pane's status capsule.
/// Dragging anywhere (>= 4 pt) swaps or re-docks the pane; a plain click opens inline page jump.
private final class PaneDragCatcherView: NSView, NSDraggingSource {
    var payload: PaneDragPayload?
    weak var previewSourceView: NSView?
    var onBeforeSnapshot: (() -> Void)?
    var onAfterSnapshot: (() -> Void)?
    var onDraggingStateChanged: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onMenuRequested: (() -> NSMenu?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("paneDragCatcher")
        setAccessibilityElement(false)
        refreshLanguage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshLanguage() {
        toolTip = L10n.text("Click to jump to page, or drag to swap/move pane", "点击跳页，或拖动以交换/移动窗格")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenuRequested?()
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1, payload != nil else {
            super.mouseDown(with: event)
            return
        }
        let start = event.locationInWindow
        while let next = NSApp.nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            switch next.type {
            case .leftMouseDragged:
                let distance = hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y)
                guard distance >= 4 else { continue }
                beginPaneDrag(with: next)
                return
            case .leftMouseUp:
                let point = convert(next.locationInWindow, from: nil)
                if bounds.contains(point) { onClick?() }
                return
            default:
                continue
            }
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDraggingStateChanged?(false)
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    private func beginPaneDrag(with event: NSEvent) {
        guard let item = payload?.makePasteboardItem() else { return }
        onDraggingStateChanged?(true)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let source = previewSourceView ?? self
        onBeforeSnapshot?()
        let image = snapshot(of: source)
        onAfterSnapshot?()
        let origin = convert(source.bounds.origin, from: source)
        draggingItem.setDraggingFrame(NSRect(origin: origin, size: source.bounds.size), contents: image)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    private func snapshot(of view: NSView) -> NSImage {
        guard view.bounds.width > 0, view.bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return NSImage(size: view.bounds.size)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

/// Clickable restore-split icon button with hover tint and pointing-hand cursor.
private final class PaneZoomIndicatorButton: NSButton {
    var onMenuRequested: (() -> NSMenu?)?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = ReaderStatusBarView.cornerRadius
        layer?.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshHoverTint()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshHoverTint()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenuRequested?()
    }

    func refreshHoverTint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isHovered
                ? NightModeStyle.primaryTextColor.withAlphaComponent(0.11).cgColor
                : NSColor.clear.cgColor
            contentTintColor = isHovered
                ? NightModeStyle.primaryTextColor
                : NightModeStyle.primaryTextColor.withAlphaComponent(0.85)
        }
    }
}

/// Floating capsule in the bottom-right corner of each reader pane.
/// Subclasses NSStackView directly so arranged items share a single flat surface layer.
final class ReaderStatusBarView: NSStackView {
    static let barHeight: CGFloat = TabChrome.glassHeight
    static let cornerRadius: CGFloat = barHeight / 2

    private var glassBackground: NSView?
    private var hoverTrackingArea: NSTrackingArea?
    var onHoverChanged: ((Bool) -> Void)?
    var onMenuRequested: (() -> NSMenu?)?

    var usesGlass = false {
        didSet {
            guard oldValue != usesGlass else { return }
            refreshSurface()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("readerStatusBar")
        wantsLayer = true
        orientation = .horizontal
        alignment = .centerY
        spacing = 0
        detachesHiddenViews = true
        heightAnchor.constraint(equalToConstant: Self.barHeight).isActive = true
        refreshSurface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenuRequested?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    func refreshSurface() {
        let glassEnabled: Bool
        if #available(macOS 26.0, *), usesGlass {
            glassEnabled = true
            if glassBackground == nil {
                let glass = NSGlassEffectView()
                glass.identifier = .init("readerStatusBarGlass")
                glass.translatesAutoresizingMaskIntoConstraints = false
                glass.style = .regular
                glass.cornerRadius = Self.cornerRadius
                glass.setAccessibilityElement(false)
                addSubview(glass, positioned: .below, relativeTo: nil)
                NSLayoutConstraint.activate([
                    glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                    glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                    glass.topAnchor.constraint(equalTo: topAnchor),
                    glass.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
                glassBackground = glass
            }
            (glassBackground as? NSGlassEffectView)?.refreshSelectionTint()
        } else {
            glassEnabled = false
            glassBackground?.removeFromSuperview()
            glassBackground = nil
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerCurve = .continuous
            layer?.cornerRadius = Self.cornerRadius
            layer?.masksToBounds = !glassEnabled
            layer?.backgroundColor = glassEnabled
                ? nil
                : NightModeStyle.readerBackdropColor.withAlphaComponent(0.92).cgColor
            layer?.borderColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.11).cgColor
            layer?.borderWidth = glassEnabled ? 0 : 0.5
        }
    }
}

final class PDFContainerView: NSView {
    let readingFocusOverlay = ReadingFocusOverlayView()
    let presentationOverlay = PresentationAnnotationOverlayView()
    let statusBar = ReaderStatusBarView()
    private lazy var statusTrailing = statusBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
    private let dragCatcher = PaneDragCatcherView()
    let panLockIndicator = NSImageView()
    private let lockDivider = NSView()
    private let paneDivider = NSView()
    private let paneSlot = NSView()
    private let paneLabel = PaneNumberLabel(labelWithString: "")
    private let paneDragIcon = NSImageView()
    private let zoomButton = PaneZoomIndicatorButton(frame: .zero)
    private var isGlobalLock = false
    private var isPanLocked = false
    private var isPageCounterVisible = false
    private var isStatusBarAllowed = false
    private var isStatusBarHovered = false
    private var isDraggingPane = false
    private var isShowingDragIcon = false
    private var paneNumber: Int?
    private var totalPanes = 1
    private var isPaneFocused = false
    private var isPaneZoomed = false
    private var paneDragPayload: PaneDragPayload?

    let pageCounterView = ReaderPageCounterView()
    let areaSelectionOverlay = ReaderAreaSelectionView()
    var onRestoreSplitZoom: (() -> Void)?
    var onEqualizeSplit: (() -> Void)?
    var onClosePane: (() -> Void)?
    var onExitSplit: (() -> Void)?

    var usesGlass: Bool {
        get { statusBar.usesGlass }
        set { statusBar.usesGlass = newValue }
    }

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
        statusBar.isHidden = true
        statusBar.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.isStatusBarHovered = hovered
            self.syncStatusBarItems(animated: true)
        }
        statusBar.onMenuRequested = { [weak self] in
            self?.makeSplitStatusContextMenu()
        }

        pageCounterView.onEditingStateChanged = { [weak self] _ in
            self?.syncStatusBarItems()
        }

        panLockIndicator.identifier = .init("panLockIndicator")
        panLockIndicator.symbolConfiguration = .init(pointSize: 10.5, weight: .medium)
        panLockIndicator.isHidden = true

        paneSlot.translatesAutoresizingMaskIntoConstraints = false
        paneSlot.isHidden = true
        paneLabel.translatesAutoresizingMaskIntoConstraints = false
        paneDragIcon.identifier = .init("paneDragHandle")
        paneDragIcon.translatesAutoresizingMaskIntoConstraints = false
        paneDragIcon.image = NSImage(
            systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right",
            accessibilityDescription: L10n.text("Drag to swap or move pane", "拖动以交换或移动窗格")
        )?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        paneDragIcon.isHidden = true
        paneSlot.addSubview(paneLabel)
        paneSlot.addSubview(paneDragIcon)
        NSLayoutConstraint.activate([
            paneSlot.widthAnchor.constraint(equalToConstant: ReaderStatusBarView.barHeight),
            paneSlot.heightAnchor.constraint(equalToConstant: ReaderStatusBarView.barHeight),
            paneLabel.centerXAnchor.constraint(equalTo: paneSlot.centerXAnchor),
            paneLabel.centerYAnchor.constraint(equalTo: paneSlot.centerYAnchor),
            paneDragIcon.centerXAnchor.constraint(equalTo: paneSlot.centerXAnchor),
            paneDragIcon.centerYAnchor.constraint(equalTo: paneSlot.centerYAnchor),
        ])

        zoomButton.identifier = .init("paneZoomIndicator")
        zoomButton.isBordered = false
        zoomButton.bezelStyle = .regularSquare
        zoomButton.focusRingType = .none
        zoomButton.imagePosition = .imageOnly
        zoomButton.target = self
        zoomButton.action = #selector(handleRestoreSplitZoom)
        zoomButton.onMenuRequested = { [weak self] in
            self?.makeSplitStatusContextMenu()
        }
        zoomButton.isHidden = true

        for separator in [lockDivider, paneDivider] {
            separator.wantsLayer = true
            separator.isHidden = true
            separator.setAccessibilityElement(false)
            separator.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                separator.widthAnchor.constraint(equalToConstant: 1),
                separator.heightAnchor.constraint(equalToConstant: 10),
            ])
        }

        let arranged: [NSView] = [
            panLockIndicator, lockDivider,
            pageCounterView, paneDivider,
            paneSlot, zoomButton,
        ]
        for item in arranged {
            statusBar.addArrangedSubview(item)
        }

        dragCatcher.translatesAutoresizingMaskIntoConstraints = false
        dragCatcher.isHidden = true
        dragCatcher.previewSourceView = statusBar
        dragCatcher.onBeforeSnapshot = { [weak self] in
            // Snapshot the readable page/pane capsule rather than the hover icon.
            self?.paneDragIcon.isHidden = true
            self?.paneDragIcon.alphaValue = 0
            self?.paneLabel.alphaValue = 1
        }
        dragCatcher.onAfterSnapshot = { [weak self] in
            self?.syncStatusBarItems()
        }
        dragCatcher.onDraggingStateChanged = { [weak self] dragging in
            guard let self else { return }
            self.isDraggingPane = dragging
            if !dragging { self.isStatusBarHovered = false }
            self.syncStatusBarItems()
        }
        dragCatcher.onClick = { [weak self] in
            guard let self, self.isPageCounterVisible else { return }
            self.pageCounterView.beginEditing()
        }
        dragCatcher.onMenuRequested = { [weak self] in
            self?.makeSplitStatusContextMenu()
        }
        statusBar.addSubview(dragCatcher)

        addSubview(statusBar)
        NSLayoutConstraint.activate([
            statusTrailing,
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            panLockIndicator.widthAnchor.constraint(equalToConstant: ReaderStatusBarView.barHeight),
            zoomButton.widthAnchor.constraint(equalToConstant: ReaderStatusBarView.barHeight),
            zoomButton.heightAnchor.constraint(equalToConstant: ReaderStatusBarView.barHeight),
            dragCatcher.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            dragCatcher.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            dragCatcher.topAnchor.constraint(equalTo: statusBar.topAnchor),
            dragCatcher.bottomAnchor.constraint(equalTo: statusBar.bottomAnchor),
        ])
        refreshStatusLanguage()
        refreshStatusColors()
    }

    private func makeSplitStatusContextMenu() -> NSMenu? {
        guard paneNumber != nil else { return nil }
        let menu = NSMenu()
        if isPaneZoomed {
            let restore = NSMenuItem(
                title: L10n.text("Restore Split", "恢复分屏"),
                action: #selector(handleRestoreSplitZoom),
                keyEquivalent: ""
            )
            restore.target = self
            menu.addItem(restore)
        } else {
            let expand = NSMenuItem(
                title: L10n.text("Expand Pane", "临时全展此窗格"),
                action: #selector(handleRestoreSplitZoom),
                keyEquivalent: ""
            )
            expand.target = self
            menu.addItem(expand)

            let equalize = NSMenuItem(
                title: L10n.text("Equalize Split", "均分分屏比例"),
                action: #selector(handleEqualizeSplit),
                keyEquivalent: ""
            )
            equalize.target = self
            menu.addItem(equalize)

            menu.addItem(.separator())

            let closePane = NSMenuItem(
                title: L10n.text("Close Pane", "关闭此窗格"),
                action: #selector(handleClosePane),
                keyEquivalent: ""
            )
            closePane.target = self
            menu.addItem(closePane)
        }

        let exitSplit = NSMenuItem(
            title: L10n.text("Exit Split", "退出分屏"),
            action: #selector(handleExitSplit),
            keyEquivalent: ""
        )
        exitSplit.target = self
        menu.addItem(exitSplit)
        return menu
    }

    @objc private func handleRestoreSplitZoom() { onRestoreSplitZoom?() }
    @objc private func handleEqualizeSplit() { onEqualizeSplit?() }
    @objc private func handleClosePane() { onClosePane?() }
    @objc private func handleExitSplit() { onExitSplit?() }

    func positionStatusBar(avoiding rail: NSRect) {
        let corner = NSRect(x: bounds.maxX - 48, y: bounds.minY + 8, width: 38, height: ReaderStatusBarView.barHeight)
        let inset = corner.intersects(rail) ? bounds.maxX - rail.minX + 6 : 10
        if statusTrailing.constant != -inset { statusTrailing.constant = -inset }
    }

    func setStatusBarAllowed(_ allowed: Bool, showsPageCounter: Bool) {
        isStatusBarAllowed = allowed
        isPageCounterVisible = allowed && showsPageCounter
        pageCounterView.isHidden = !isPageCounterVisible
        syncStatusBarItems()
    }

    func setPaneNumber(
        _ number: Int?,
        totalPanes: Int = 1,
        focused: Bool,
        isZoomed: Bool = false,
        dragPayload: PaneDragPayload? = nil
    ) {
        self.paneNumber = number
        self.totalPanes = max(totalPanes, 1)
        self.isPaneFocused = focused
        self.isPaneZoomed = isZoomed
        self.paneDragPayload = dragPayload
        dragCatcher.payload = isZoomed ? nil : dragPayload
        if isZoomed || dragPayload == nil {
            isDraggingPane = false
        }
        paneLabel.configure(number.map { [$0] } ?? [], focused: focused ? number : nil)
        updateZoomButtonAppearance()
        syncStatusBarItems()
    }

    func updatePanLock(locked: Bool, global: Bool) {
        isPanLocked = locked
        panLockIndicator.isHidden = !locked
        if locked, panLockIndicator.image == nil || isGlobalLock != global {
            isGlobalLock = global
            panLockIndicator.image = NSImage(systemSymbolName: global ? "lock.fill" : "lock", accessibilityDescription: nil)
            refreshStatusLanguage()
        }
        syncStatusBarItems()
    }

    private func syncStatusBarItems(animated: Bool = false) {
        let showLock = isPanLocked
        let showCounter = isPageCounterVisible
        let showZoom = isPaneZoomed && paneNumber != nil
        // Keep pane number and drag entry available in splits even when the page counter is hidden.
        let showPaneSlot = !showZoom && paneNumber != nil

        panLockIndicator.isHidden = !showLock
        pageCounterView.isHidden = !showCounter
        paneSlot.isHidden = !showPaneSlot
        zoomButton.isHidden = !showZoom

        let trailingGroupVisible = showPaneSlot || showZoom
        lockDivider.isHidden = !(showLock && (showCounter || trailingGroupVisible))
        paneDivider.isHidden = !(showCounter && trailingGroupVisible)

        let hasAnyContent = showLock || showCounter || trailingGroupVisible
        let canDragPane = hasAnyContent && !isPaneZoomed && !pageCounterView.isEditing && paneDragPayload != nil
        let showDragIcon = canDragPane && showPaneSlot && (isStatusBarHovered || isDraggingPane)

        let shouldAnimate = animated
            && isShowingDragIcon != showDragIcon
            && window?.isVisible == true
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        isShowingDragIcon = showDragIcon

        if shouldAnimate {
            if showDragIcon {
                paneDragIcon.alphaValue = 0
                paneDragIcon.isHidden = false
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                paneDragIcon.animator().alphaValue = showDragIcon ? 1 : 0
                paneLabel.animator().alphaValue = showDragIcon ? 0 : 1
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.paneDragIcon.isHidden = !self.isShowingDragIcon
                }
            })
        } else {
            paneDragIcon.isHidden = !showDragIcon
            paneDragIcon.alphaValue = showDragIcon ? 1 : 0
            paneLabel.alphaValue = showDragIcon ? 0 : 1
        }

        dragCatcher.isHidden = !canDragPane
        statusBar.isHidden = !isStatusBarAllowed || !hasAnyContent
    }

    private func updateZoomButtonAppearance() {
        guard isPaneZoomed, let paneNumber else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let icon = NSImage(
                systemSymbolName: "arrow.down.right.and.arrow.up.left",
                accessibilityDescription: L10n.text("Restore Split", "恢复分屏")
            )?.withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold))
            zoomButton.image = icon
            zoomButton.title = ""
            zoomButton.refreshHoverTint()
            let label = L10n.text(
                "Pane \(paneNumber) of \(totalPanes) expanded — click to restore split",
                "已临时全展窗格 \(paneNumber)/\(totalPanes) — 点击恢复分屏"
            )
            zoomButton.toolTip = label
            zoomButton.setAccessibilityLabel(label)
        }
    }

    func refreshStatusLanguage() {
        dragCatcher.refreshLanguage()
        pageCounterView.refreshLanguage()
        panLockIndicator.setAccessibilityLabel(isGlobalLock ? L10n.text("Global Lock", "全局锁定") : L10n.text("Locked", "已锁定"))
        updateZoomButtonAppearance()
    }

    private func refreshStatusColors() {
        statusBar.refreshSurface()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dividerColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.13).cgColor
            lockDivider.layer?.backgroundColor = dividerColor
            paneDivider.layer?.backgroundColor = dividerColor
            panLockIndicator.contentTintColor = NightModeStyle.secondaryTextColor
            paneDragIcon.contentTintColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.85)
        }
        paneLabel.refreshColors()
        pageCounterView.refreshThemeAppearance()
        updateZoomButtonAppearance()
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

#if DEBUG
extension PDFContainerView {
    var testingDragHandle: NSView { paneDragIcon }
    var testingDragCatcher: NSView { dragCatcher }
    var testingZoomButton: NSButton { zoomButton }
    var testingStatusBarContextMenu: NSMenu? { makeSplitStatusContextMenu() }
    func testingSetStatusBarHovered(_ hovered: Bool) {
        isStatusBarHovered = hovered
        syncStatusBarItems()
    }
}
#endif
