import AppKit
import PDFKit

/// A pane-local preview. Only the explicit jump enters the reader's history.
@MainActor
final class ReaderReferencePreviewController: NSObject, NSWindowDelegate {
    var onNavigate: ((PDFDestination) -> Void)?
    var onSplit: ((PDFDestination, ReaderSplitLayout) -> Bool)?
    private(set) var content: ReferencePreviewViewController?
    private var panel: ReferencePreviewPanel?

    @discardableResult
    func show(destination: PDFDestination, anchor: NSRect, in source: PDFView) -> Bool {
        guard let document = source.document, let page = destination.page,
              page.document === document, source.window != nil,
              !anchor.intersection(source.visibleRect).isEmpty else { return false }
        guard let content = ReferencePreviewViewController(destination: destination, document: document) else { return false }
        close()
        content.onClose = { [weak self] in self?.close() }
        content.onNavigate = { [weak self, weak source] destination in
            guard let self else { return }
            self.close()
            guard source?.document === document else { return }
            self.onNavigate?(destination)
        }
        content.onSplit = { [weak self, weak source] destination, layout in
            guard let self, source?.document === document else { return }
            if self.onSplit?(destination, layout) == true { self.dismissUnlessPinned() }
        }
        let available = source.window?.screen?.visibleFrame.size ?? source.bounds.size
        content.preferredContentSize = NSSize(
            width: min(580, max(280, available.width - 80)),
            height: min(360, max(200, available.height - 120))
        )
        guard let owner = source.window else { return false }
        let panel = ReferencePreviewPanel(
            contentRect: NSRect(origin: .zero, size: content.preferredContentSize),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.appearance = source.effectiveAppearance
        panel.contentViewController = content
        panel.minSize = NSSize(width: 280, height: 200)
        panel.delegate = self
        let screenFrame = (owner.screen?.visibleFrame ?? owner.frame).insetBy(dx: 8, dy: 8)
        let anchorFrame = owner.convertToScreen(source.convert(anchor.intersection(source.visibleRect), to: nil))
        let size = content.preferredContentSize
        let y = anchorFrame.maxY + 6 + size.height <= screenFrame.maxY
            ? anchorFrame.maxY + 6 : anchorFrame.minY - 6 - size.height
        panel.setFrameOrigin(NSPoint(
            x: min(max(anchorFrame.midX - size.width / 2, screenFrame.minX), screenFrame.maxX - size.width),
            y: min(max(y, screenFrame.minY), screenFrame.maxY - size.height)
        ))
        self.content = content
        self.panel = panel
        owner.addChildWindow(panel, ordered: .above)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissPreview), name: NSWindow.willCloseNotification, object: owner)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissPreview), name: NSApplication.didResignActiveNotification, object: NSApp)
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        content?.stopObservingScroll()
        content = nil
        NotificationCenter.default.removeObserver(self)
        let owner = panel.parent
        let restoreFocus = panel.isKeyWindow
        panel.delegate = nil
        owner?.removeChildWindow(panel)
        panel.close()
        if restoreFocus, owner?.isVisible == true { owner?.makeKey() }
    }

    func dismissUnlessPinned() {
        guard content?.isPinned != true else { return }
        close()
    }

    func windowDidResignKey(_ notification: Notification) { dismissUnlessPinned() }
    @objc private func dismissPreview(_ notification: Notification) {
        if notification.name == NSWindow.willCloseNotification { close() }
        else { dismissUnlessPinned() }
    }

    func applyTheme() {
        panel?.appearance = panel?.parent?.effectiveAppearance
        content?.applyTheme()
    }
}

private final class ReferencePreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ReferencePreviewDragView: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

/// Resolve links against the source page; the displayed document contains only a copy.
private final class ReferencePDFView: PDFView {
    var onCancel: (() -> Void)?
    var onInternalLink: ((PDFDestination) -> Void)?
    var onSplit: ((ReaderSplitLayout) -> Void)?
    var sourcePage: ((PDFPage) -> PDFPage?)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.charactersIgnoringModifiers?.lowercased() == "b", modifiers.isSubset(of: [.shift]) {
            onSplit?(modifiers.contains(.shift) ? .stacked : .sideBySide)
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let page = page(for: point, nearest: false), let sourcePage = sourcePage?(page),
           let annotation = sourcePage.annotations.first(where: {
               ($0.type == "Link" || $0.type == "Widget")
                   && $0.bounds.contains(convert(point, to: page))
           }) {
            if event.clickCount == 1, annotation.type == "Link",
               let destination = ReferenceLinkDestination.resolve(annotation),
               destination.page?.document === sourcePage.document {
                onInternalLink?(destination)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }
}

@MainActor
final class ReferencePreviewViewController: NSViewController {
    private struct Viewport {
        let sourcePageIndex: Int
        let loadedPages: ClosedRange<Int>
        let bounds: NSRect
        let scaleFactor: CGFloat
    }

    private struct Visit {
        let destination: PDFDestination
        var viewport: Viewport?
    }

    var onNavigate: ((PDFDestination) -> Void)?
    var onSplit: ((PDFDestination, ReaderSplitLayout) -> Void)?
    var onClose: (() -> Void)?
    private(set) var isPinned = false
    private(set) var destination: PDFDestination
    private let sourceDocument: PDFDocument
    private var pages: ReferencePreviewPageWindow
    private let preview = ReferencePDFView()
    private let jump = NSButton()
    private let drag = ReferencePreviewDragView()
    private let back = NSButton()
    private let forward = NSButton()
    private let pin = NSButton()
    private let split = NSButton()
    private let closeButton = NSButton()
    private var hasPositioned = false
    private var isUpdatingPages = false
    private weak var observedClipView: NSClipView?
    private var lastClipOrigin: NSPoint?
    private var scrollMonitor: Any?
    private var visits: [Visit]
    private var visitIndex = 0

    var canGoBack: Bool { visitIndex > 0 }
    var canGoForward: Bool { visitIndex + 1 < visits.count }

    private var pageTitle: String {
        guard let page = destination.page else { return "" }
        return String(sourceDocument.index(for: page) + 1)
    }

    init?(destination: PDFDestination, document: PDFDocument) {
        guard let page = destination.page, page.document === document,
              let pages = ReferencePreviewPageWindow(document: document, pageIndex: document.index(for: page)) else { return nil }
        self.destination = destination
        sourceDocument = document
        visits = [Visit(destination: destination)]
        self.pages = pages
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.setAccessibilityLabel(L10n.text("Reference · Page \(pageTitle)", "引用 · 第 \(pageTitle) 页"))
        jump.title = ""
        jump.identifier = NSUserInterfaceItemIdentifier("referencePreviewJump")
        jump.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: L10n.text("Jump to reference", "跳转到引用"))
        jump.setAccessibilityLabel(L10n.text("Jump to reference · Page \(pageTitle)", "跳转到引用 · 第 \(pageTitle) 页"))
        jump.imagePosition = .imageOnly
        jump.isBordered = false
        jump.target = self
        jump.action = #selector(jumpToReference)
        jump.toolTip = L10n.text("Jump to reference · Page \(pageTitle) (Command-click a link to jump directly)", "跳转到引用 · 第 \(pageTitle) 页（按住 Command 点击链接可直接跳转）")
        jump.wantsLayer = true
        jump.layer?.cornerRadius = 4
        jump.focusRingType = .none
        refreshLanguage()
        preview.displayMode = .singlePageContinuous
        preview.displayBox = .cropBox
        preview.displaysPageBreaks = false
        preview.pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        preview.autoScales = false
        preview.document = pages.document
        preview.sourcePage = { [weak self] page in
            guard let self, let index = self.pages.sourceIndex(for: page) else { return nil }
            return self.sourceDocument.page(at: index)
        }
        preview.onCancel = { [weak self] in self?.onClose?() }
        preview.onInternalLink = { [weak self] destination in self?.navigate(to: destination) }
        preview.onSplit = { [weak self] layout in self?.openSplit(layout: layout) }
        for child in [preview, drag, back, forward, pin, split, jump, closeButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            back.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            back.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            back.widthAnchor.constraint(equalToConstant: 24),
            back.heightAnchor.constraint(equalToConstant: 24),
            forward.topAnchor.constraint(equalTo: back.topAnchor),
            forward.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 2),
            forward.widthAnchor.constraint(equalToConstant: 24),
            forward.heightAnchor.constraint(equalToConstant: 24),
            jump.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            jump.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -2),
            jump.widthAnchor.constraint(equalToConstant: 24),
            jump.heightAnchor.constraint(equalToConstant: 24),
            closeButton.topAnchor.constraint(equalTo: back.topAnchor),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),
            split.topAnchor.constraint(equalTo: back.topAnchor),
            split.trailingAnchor.constraint(equalTo: jump.leadingAnchor, constant: -2),
            split.widthAnchor.constraint(equalToConstant: 24),
            split.heightAnchor.constraint(equalToConstant: 24),
            pin.topAnchor.constraint(equalTo: back.topAnchor),
            pin.trailingAnchor.constraint(equalTo: split.leadingAnchor, constant: -2),
            pin.widthAnchor.constraint(equalToConstant: 24),
            pin.heightAnchor.constraint(equalToConstant: 24),
            drag.topAnchor.constraint(equalTo: view.topAnchor),
            drag.leadingAnchor.constraint(equalTo: forward.trailingAnchor, constant: 2),
            drag.trailingAnchor.constraint(equalTo: pin.leadingAnchor, constant: -2),
            drag.heightAnchor.constraint(equalToConstant: 30),
            preview.topAnchor.constraint(equalTo: view.topAnchor),
            preview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            preview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        applyTheme()
    }

    func refreshLanguage() {
        configureHistoryButton(back, identifier: "referencePreviewBack", symbol: "chevron.left",
                               label: L10n.text("Back", "后退"), action: #selector(goBack))
        configureHistoryButton(forward, identifier: "referencePreviewForward", symbol: "chevron.right",
                               label: L10n.text("Forward", "前进"), action: #selector(goForward))
        configureHistoryButton(pin, identifier: "referencePreviewPin", symbol: "pin",
                               label: L10n.text("Keep preview open", "保持预览打开"), action: #selector(togglePin))
        configureHistoryButton(split, identifier: "referencePreviewSplit", symbol: "rectangle.split.2x1",
                               label: L10n.text("Open in new split (B; Shift+B below)", "在新分栏中打开（B；Shift+B 在下方打开）"), action: #selector(splitReference))
        configureHistoryButton(closeButton, identifier: "referencePreviewClose", symbol: "xmark",
                               label: L10n.text("Close preview (Esc)", "关闭预览（Esc）"), action: #selector(closePreview))
        drag.toolTip = L10n.text("Drag to move preview; drag an edge to resize", "拖动以移动预览；拖动边缘以调整大小")
        refreshPin()
        refreshNavigationControls()
    }

    private func configureHistoryButton(_ button: NSButton, identifier: String, symbol: String,
                                        label: String, action: Selector) {
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.focusRingType = .none
    }

    @discardableResult
    func navigate(to destination: PDFDestination) -> Bool {
        guard let page = destination.page, page.document === sourceDocument,
              let pages = ReferencePreviewPageWindow(document: sourceDocument, pageIndex: sourceDocument.index(for: page)) else { return false }
        captureViewport()
        visits.removeSubrange((visitIndex + 1)..<visits.count)
        visits.append(Visit(destination: destination))
        visitIndex = visits.count - 1
        display(destination: destination, pages: pages)
        return true
    }

    @objc func goBack() { moveInHistory(to: visitIndex - 1) }
    @objc func goForward() { moveInHistory(to: visitIndex + 1) }

    private func moveInHistory(to index: Int) {
        guard visits.indices.contains(index), index != visitIndex,
              let page = visits[index].destination.page else { return }
        let viewport = visits[index].viewport
        let pageIndex = viewport?.sourcePageIndex ?? sourceDocument.index(for: page)
        guard let pages = ReferencePreviewPageWindow(document: sourceDocument, pageIndex: pageIndex) else { return }
        if let viewport {
            while let first = pages.sourceIndices.first, first > viewport.loadedPages.lowerBound {
                guard pages.extend(forward: false, keeping: pageIndex) else { break }
            }
            while let last = pages.sourceIndices.last, last < viewport.loadedPages.upperBound {
                guard pages.extend(forward: true, keeping: pageIndex) else { break }
            }
        }
        captureViewport()
        visitIndex = index
        display(destination: visits[index].destination, pages: pages)
    }

    private func captureViewport() {
        visits[visitIndex].viewport = currentViewport()
    }

    private func currentViewport() -> Viewport? {
        guard isViewLoaded, hasPositioned,
              let page = preview.page(for: NSPoint(x: preview.bounds.midX, y: preview.bounds.midY), nearest: true),
              let index = pages.sourceIndex(for: page),
              let first = pages.sourceIndices.first, let last = pages.sourceIndices.last else { return nil }
        return Viewport(sourcePageIndex: index, loadedPages: first...last,
                        bounds: preview.convert(preview.bounds, to: page), scaleFactor: preview.scaleFactor)
    }

    private func display(destination: PDFDestination, pages: ReferencePreviewPageWindow) {
        self.destination = destination
        hasPositioned = false
        self.pages = pages
        preview.document = pages.document
        guard isViewLoaded else { return }
        refreshNavigationControls()
        positionReference()
        view.window?.makeFirstResponder(preview)
    }

    private func refreshNavigationControls() {
        view.setAccessibilityLabel(L10n.text("Reference · Page \(pageTitle)", "引用 · 第 \(pageTitle) 页"))
        jump.setAccessibilityLabel(L10n.text("Jump to reference · Page \(pageTitle)", "跳转到引用 · 第 \(pageTitle) 页"))
        jump.toolTip = L10n.text("Jump to reference · Page \(pageTitle)", "跳转到引用 · 第 \(pageTitle) 页")
        back.isEnabled = canGoBack
        forward.isEnabled = canGoForward
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        positionReference()
        observeScrollBounds()
        view.window?.makeFirstResponder(preview)
        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.view.window,
                      self.preview.bounds.contains(self.preview.convert(event.locationInWindow, from: nil)),
                      abs(event.scrollingDeltaY) > 0 else { return event }
                self.prepareForScroll(forward: event.scrollingDeltaY < 0)
                return event
            }
        }
    }

    override func viewWillDisappear() {
        stopObservingScroll()
        super.viewWillDisappear()
    }

    func stopObservingScroll() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let observedClipView {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClipView)
        }
        observedClipView = nil
    }

    func positionReference() {
        guard !hasPositioned, let targetPage = destination.page,
              let page = pages.page(atSourceIndex: visits[visitIndex].viewport?.sourcePageIndex ?? sourceDocument.index(for: targetPage)) else { return }
        isUpdatingPages = true
        defer {
            isUpdatingPages = false
            observeScrollBounds()
        }
        view.layoutSubtreeIfNeeded()
        guard preview.bounds.width > 24, preview.bounds.height > 24 else { return }
        preview.go(to: page)
        preview.layoutDocumentView()
        guard let scrollView = preview.documentView?.enclosingScrollView else { return }
        scrollView.scrollerStyle = .overlay
        scrollView.hasHorizontalScroller = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        scrollView.tile()
        let pageBounds = page.bounds(for: .cropBox)
        let width = preview.convert(pageBounds, from: page).width
        guard width > 0 else { return }
        hasPositioned = true
        // PDFKit's clip bounds can use scaled document units after navigation.
        let viewport = preview.convert(scrollView.contentView.bounds, from: scrollView.contentView).size
        preview.scaleFactor *= viewport.width / width
        preview.layoutDocumentView()

        if let viewport = visits[visitIndex].viewport {
            preview.scaleFactor = viewport.scaleFactor
            preview.layoutDocumentView()
            preview.go(to: viewport.bounds, on: page)
            return
        }

        // PDF null coordinates mean the page edge. Work in view coordinates so
        // the crop remains upright for rotated pages as well.
        let point = NSPoint(
            x: Self.coordinate(destination.point.x, lower: pageBounds.minX, upper: pageBounds.maxX, unspecified: pageBounds.minX),
            y: Self.coordinate(destination.point.y, lower: pageBounds.minY, upper: pageBounds.maxY, unspecified: pageBounds.maxY)
        )
        var contentBounds = pageBounds
        if let text = page.string {
            let characters = Array(text.utf16)
            let characterBounds = (0..<min(characters.count, page.numberOfCharacters)).compactMap { index -> NSRect? in
                if let scalar = UnicodeScalar(characters[index]), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    return nil
                }
                let glyph = page.characterBounds(at: index).intersection(pageBounds)
                guard !glyph.isEmpty, !glyph.isNull, !glyph.isInfinite else { return nil }
                return preview.convert(glyph, from: page)
            }
            let hasTarget = destination.point.x.isFinite && destination.point.x != kPDFDestinationUnspecifiedValue
                && destination.point.y.isFinite && destination.point.y != kPDFDestinationUnspecifiedValue
            let renderedPage = preview.convert(pageBounds, from: page)
            // At a quarter turn, ordinary text lines run vertically; their line
            // spacing must not be mistaken for gutters between upright columns.
            let column = hasTarget && page.rotation % 180 == 0 ? ReferencePreviewColumnLayout.columnBounds(
                characterBounds: characterBounds,
                pageBounds: renderedPage,
                target: preview.convert(point, from: page)
            ) : nil
            let textBounds = characterBounds.reduce(NSRect.null) { $0.union($1) }
            if let column {
                contentBounds = preview.convert(column, to: page)
                preview.scaleFactor *= viewport.width / column.width
                preview.layoutDocumentView()
            } else if !textBounds.isNull, textBounds.width > 0, viewport.width > 24 {
                // Fit visible glyphs with 12pt side margins at the resulting scale.
                let padding = textBounds.width * 12 / (viewport.width - 24)
                let textWidth = NSRect(x: textBounds.minX - padding, y: renderedPage.minY,
                                       width: textBounds.width + padding * 2, height: renderedPage.height)
                contentBounds = preview.convert(textWidth, to: page)
                preview.scaleFactor *= viewport.width / textWidth.width
                preview.layoutDocumentView()
            }
        }
        let target = preview.convert(point, from: page)
        let pageRect = preview.convert(pageBounds, from: page)
        let contentRect = preview.convert(contentBounds, from: page)
        let height = min(viewport.height, pageRect.height)
        let desiredY = preview.isFlipped ? target.y - 24 : target.y - height + 24
        let rect = NSRect(
            x: contentRect.minX,
            y: min(max(desiredY, pageRect.minY), pageRect.maxY - height),
            width: contentRect.width,
            height: height
        )
        preview.go(to: preview.convert(rect, to: page), on: page)
    }

    private func observeScrollBounds() {
        guard let clip = preview.documentView?.enclosingScrollView?.contentView else { return }
        if observedClipView !== clip {
            if let observedClipView {
                NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClipView)
            }
            observedClipView = clip
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrollBoundsChanged),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
        }
        lastClipOrigin = clip.bounds.origin
    }

    @objc private func scrollBoundsChanged() {
        guard let clip = observedClipView else { return }
        let previous = lastClipOrigin
        lastClipOrigin = clip.bounds.origin
        guard !isUpdatingPages, hasPositioned, let previous,
              abs(previous.y - clip.bounds.origin.y) > 0.5 else { return }
        let forward = clip.isFlipped ? clip.bounds.origin.y > previous.y : clip.bounds.origin.y < previous.y
        prepareForScroll(forward: forward)
    }

    /// Called for actual scrolling, never for the initial link positioning.
    /// Restore in source-page coordinates after inserting or evicting a copy;
    /// an insertion above the reader otherwise shifts PDFKit's document origin.
    func prepareForScroll(forward: Bool) {
        guard !isUpdatingPages, let viewport = currentViewport(),
              let edgeIndex = forward ? pages.sourceIndices.last : pages.sourceIndices.first,
              let edgePage = pages.page(atSourceIndex: edgeIndex) else { return }
        let edge = preview.convert(edgePage.bounds(for: .cropBox), from: edgePage)
        let visible = preview.bounds
        let distance: CGFloat
        if forward {
            distance = preview.isFlipped ? edge.maxY - visible.maxY : visible.minY - edge.minY
        } else {
            distance = preview.isFlipped ? visible.minY - edge.minY : edge.maxY - visible.maxY
        }
        guard distance < min(180, visible.height * 0.5) else { return }
        isUpdatingPages = true
        defer {
            isUpdatingPages = false
            observeScrollBounds()
        }
        guard pages.extend(forward: forward, keeping: viewport.sourcePageIndex),
              let page = pages.page(atSourceIndex: viewport.sourcePageIndex) else { return }
        preview.layoutDocumentView()
        preview.scaleFactor = viewport.scaleFactor
        preview.go(to: viewport.bounds, on: page)
        preview.layoutDocumentView()
    }

    var currentSourceDestination: PDFDestination? {
        guard isViewLoaded, hasPositioned else { return destination }
        let bounds = preview.bounds
        let point = NSPoint(x: bounds.minX + 1, y: preview.isFlipped ? bounds.minY + 1 : bounds.maxY - 1)
        guard let copy = preview.page(for: point, nearest: true),
              let index = pages.sourceIndex(for: copy), let page = sourceDocument.page(at: index) else { return nil }
        let pageBounds = page.bounds(for: .cropBox)
        let position = preview.convert(point, to: copy)
        return PDFDestination(page: page, at: NSPoint(
            x: min(max(position.x, pageBounds.minX), pageBounds.maxX),
            y: min(max(position.y, pageBounds.minY), pageBounds.maxY)
        ))
    }

    private func openSplit(layout: ReaderSplitLayout) {
        guard let currentSourceDestination else { return }
        onSplit?(currentSourceDestination, layout)
    }

    @objc private func splitReference() {
        openSplit(layout: NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? .stacked : .sideBySide)
    }

    @objc private func togglePin() {
        isPinned.toggle()
        refreshPin()
    }

    private func refreshPin() {
        pin.image = NSImage(systemSymbolName: isPinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pin.toolTip = isPinned ? L10n.text("Unpin preview", "取消固定预览") : L10n.text("Keep preview open", "保持预览打开")
        pin.setAccessibilityLabel(pin.toolTip)
        pin.setAccessibilityValue(isPinned ? L10n.text("Pinned", "已固定") : L10n.text("Unpinned", "未固定"))
    }

    @objc private func closePreview() { onClose?() }

    private static func coordinate(_ value: CGFloat, lower: CGFloat, upper: CGFloat, unspecified: CGFloat) -> CGFloat {
        guard value.isFinite, value != kPDFDestinationUnspecifiedValue else { return unspecified }
        return min(max(value, lower), upper)
    }

    func applyTheme() {
        guard isViewLoaded else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NightModeStyle.readerBackdropColor.cgColor
            for button in [back, forward, pin, split, jump, closeButton] {
                button.contentTintColor = NightModeStyle.secondaryTextColor
                button.layer?.backgroundColor = NightModeStyle.paneBackgroundColor.withAlphaComponent(0.92).cgColor
            }
            preview.backgroundColor = NightModeStyle.readerBackdropColor
            preview.contentFilters = NightModeStyle.makePDFContentFilters(for: view.effectiveAppearance)
        }
    }

    override func cancelOperation(_ sender: Any?) { onClose?() }
    @objc private func jumpToReference() { onNavigate?(destination) }
}
