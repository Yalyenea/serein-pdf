import AppKit
import PDFKit

extension ReaderViewController {
    func canPerformContextCommand(_ command: ShortcutCommand, at point: NSPoint) -> Bool {
        contextAction(command, at: point) != nil
    }

    func performContextCommand(_ command: ShortcutCommand, at point: NSPoint) {
        contextAction(command, at: point)?()
    }

    private func contextAction(_ command: ShortcutCommand, at point: NSPoint) -> (() -> Void)? {
        if let textView = epubReader?.textView {
            guard command == .copySelection, textView.selectedRange().length > 0 else { return nil }
            return { textView.copy(nil) }
        }
        guard pdfEditor == nil, !isAllPagesOverviewActive, !presentationOverlay.isPresentationEnabled,
              !pdfContainerView.areaSelectionOverlay.isSelecting, displayedSessionID == targetSessionID else { return nil }
        return annotationInteraction.contextAction(command, at: point)
    }
}

/// Owns reader-local annotation UI while leaving navigation and highlight creation to the reader.
@MainActor
final class ReaderAnnotationInteractionController: NSObject {
    var activeSessionID: UUID?
    var onFocusRequested: (() -> Void)?
    var onCreateMarkupRequested: ((AnnotationMarkupType) -> DocumentHighlightGroup?)?
    var onSendSelectionToCodexRequested: ((String) -> Void)?
    var onSendPageImageToCodexRequested: ((NSImage, Int) -> Void)?
    var onTranslateSelectionRequested: ((PDFSelection) -> Void)?
    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var shouldSuppressPreview: ((String) -> Bool)?

    private let documentStore: DocumentStore
    private let pdfView: ReaderPDFView
    private weak var hostView: NSView?
    private let focusPulseView = AnnotationFocusPulseView()
    private let commentIconOverlay = CommentIconOverlayView(frame: .zero)
    private var isOverlayRefreshScheduled = false

    private var pendingFocusToken = 0
    private weak var hoveredAnnotation: PDFAnnotation?
    private var hoveredGroup: DocumentHighlightGroup?
    private var lastHoveredGroup: DocumentHighlightGroup?
    private var lastHoveredAt: Date?
    private struct MenuContext {
        let sessionID: UUID
        let document: PDFDocument
        let page: PDFPage?
        var selection: PDFSelection?
        var group: DocumentHighlightGroup?
    }
    private var previewShowWorkItem: DispatchWorkItem?
    private var previewHideWorkItem: DispatchWorkItem?
    private var isPointerOverCard = false
    private var focusHideWorkItem: DispatchWorkItem?
    private var commentEditorPanel: AnnotationCommentPanel?
    private var presentedGroup: DocumentHighlightGroup?
    private weak var markedLine: PDFAnnotation?
    private(set) var colorTools: HighlightToolsView?

    init(documentStore: DocumentStore, pdfView: ReaderPDFView) {
        self.documentStore = documentStore
        self.pdfView = pdfView
        super.init()
        focusPulseView.isHidden = true
    }

    func install(in hostView: NSView) {
        self.hostView = hostView
        hostView.addSubview(focusPulseView)
    }

    func scheduleOverlayRefresh() {
        guard isOverlayRefreshScheduled == false else { return }
        isOverlayRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isOverlayRefreshScheduled = false
            if let group = self.presentedGroup {
                self.commentEditorPanel?.updateAnchor(self.commentAnchorRect(for: group))
            }
            self.refreshCommentIcons()
            self.positionColorTools()
        }
    }

    func refreshThemeAppearance() {
        commentEditorPanel?.editor.cardView.usesGlass = documentStore.appConfiguration.layout.usesGlass
        commentEditorPanel?.refreshThemeAppearance()
        refreshColorTools()
        scheduleOverlayRefresh()
    }

    func handlePointerMoved(_ event: NSEvent?) {
        guard colorTools == nil, commentEditorPanel?.editor.isEditing != true else { return }
        guard let event, let hit = annotationHit(at: event.locationInWindow) else {
            if let hoveredGroup {
                lastHoveredGroup = hoveredGroup
                lastHoveredAt = Date()
            }
            schedulePreviewHide()
            return
        }

        cancelPendingHide()

        lastHoveredGroup = hit.group
        lastHoveredAt = Date()

        let annotationChanged = hoveredAnnotation !== hit.annotation
        let contentChanged = hoveredGroup?.comment != hit.group.comment
            || hoveredGroup?.snippet != hit.group.snippet
        guard annotationChanged || contentChanged || (commentEditorPanel == nil && previewShowWorkItem == nil) else { return }

        hoveredAnnotation = hit.annotation
        hoveredGroup = hit.group

        guard hit.group.normalizedComment.isEmpty == false else {
            cancelPendingPreview()
            dismissCommentEditor()
            return
        }

        if shouldSuppressPreview?(hit.group.groupID) == true {
            cancelPendingPreview()
            dismissCommentEditor()
            return
        }

        cancelPendingPreview()
        if presentedGroup?.groupID == hit.group.groupID && contentChanged == false { return }
        dismissCommentEditor()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.hoveredAnnotation === hit.annotation,
                      self.hoveredGroup?.groupID == hit.group.groupID else { return }
                self.previewShowWorkItem = nil
                self.showCommentCard(for: hit.group, editing: false)
            }
        }
        previewShowWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: workItem)
    }

    func makeContextMenu(for event: NSEvent) -> NSMenu? {
        dismissColorTools()
        guard let session = activeSession(), !session.isBlank, let document = pdfView.document else { return nil }
        onFocusRequested?()
        let point = pdfView.convert(event.locationInWindow, from: nil)
        let page = pdfView.page(for: point, nearest: false)
        let pagePoint = page.map { pdfView.convert(point, to: $0) }
        let link = page.flatMap { page in pagePoint.flatMap { linkAnnotation(on: page, at: $0) } }
        let hit = annotationHit(at: event.locationInWindow)
        var context = MenuContext(sessionID: session.id, document: document, page: page, group: hit?.group)
        let menu = NSMenu(title: L10n.text("Reader", "阅读器"))
        menu.autoenablesItems = false
        // Keep contextual Services and Writing Tools from appending unrelated actions.
        menu.allowsContextMenuPlugIns = false
        if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
        var surface = CommandSurface.pageMenu
        var showsCodex = false

        if let group = hit?.group {
            surface = .annotationMenu
            if document.canCopyContents {
                menu.addItem(contextMenuItem(title: L10n.text("Copy Snippet", "复制摘录"), command: .copySnippet,
                    action: #selector(copyContext(_:)), payload: context))
                if let page, let pagePoint, let formula = pdfView.selectFormula(at: pagePoint, on: page) {
                    context.selection = formula
                    menu.addItem(contextMenuItem(title: ShortcutCommand.copyAsLaTeX.menuTitle, command: .copyAsLaTeX,
                        action: #selector(copyAsLaTeX(_:)), payload: context))
                }
            }
            if document.canAddAnnotations {
                menu.addItem(contextMenuItem(title: L10n.text("Edit Comment", "编辑批注"), command: .addComment,
                    action: #selector(editContextComment(_:)), payload: context))
                menu.addItem(documentStore.appConfiguration.highlightColorItem(
                    for: group.color, appearance: pdfView.effectiveAppearance, target: self,
                    action: #selector(changeContextColor(_:)), context: context
                ))
                menu.addItem(.separator())
                menu.addItem(contextMenuItem(title: L10n.text("Delete Annotation", "删除批注"), command: .removeHighlight,
                    action: #selector(removeContextHighlight(_:)), payload: context))
            }
        } else if let link, let url = (link.action as? PDFActionURL)?.url ?? link.url {
            surface = .linkMenu
            let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            menu.addItem(contextMenuItem(title: isWeb ? L10n.text("Open in Browser", "在浏览器中打开") : L10n.text("Open Link", "打开链接"),
                command: .openLink, action: #selector(openContextURL(_:)), payload: url))
            if document.canCopyContents {
                menu.addItem(contextMenuItem(title: L10n.text("Copy Link", "复制链接"), command: .copyLink,
                    action: #selector(copyLink(_:)), payload: url))
            }
        } else if let link, let destination = ReferenceLinkDestination.resolve(link), destination.page?.document === document {
            surface = .linkMenu
            menu.addItem(contextMenuItem(title: L10n.text("Open Link", "打开链接"), command: .openLink,
                action: #selector(openInternalLink(_:)), payload: (context, destination)))
        } else {
            // Keep an explicit text selection ahead of an underlying scan image. Outside that selection,
            // an image wins over nearby text; a stale selection must never determine the clicked menu.
            if let page, let pagePoint {
                context.selection = selectedText(at: pagePoint, on: page)
            }
            let image = document.canCopyContents && context.selection == nil ? page.flatMap { page in
                pagePoint.flatMap { PDFEmbeddedImageService.region(at: $0, on: page) }
            } : nil
            if let image {
                surface = .imageMenu
                menu.addItem(contextMenuItem(title: L10n.text("Copy Image", "复制图片"), command: .copyImage,
                    action: #selector(copyImage(_:)), payload: image))
            } else {
                if context.selection == nil, let page, let pagePoint {
                    context.selection = pdfView.selectFormula(at: pagePoint, on: page)
                }
                if context.selection == nil, let page, let pagePoint {
                    let index = page.characterIndex(at: pagePoint)
                    if index >= 0, page.characterBounds(at: index).contains(pagePoint) {
                        context.selection = page.selectionForWord(at: pagePoint)?.copy() as? PDFSelection
                    }
                }
                if let selection = context.selection, !HighlightService.selectionContainsText(selection) {
                    context.selection = nil
                }
                if let selection = context.selection, HighlightService.selectionContainsText(selection) {
                    surface = .selectionMenu
                    pdfView.currentSelection = selection
                    if document.canCopyContents {
                        menu.addItem(contextMenuItem(title: L10n.text("Copy", "复制"), command: .copySelection,
                            action: #selector(copyContext(_:)), payload: context))
                        menu.addItem(contextMenuItem(title: ShortcutCommand.copyAsLaTeX.menuTitle, command: .copyAsLaTeX,
                            action: #selector(copyAsLaTeX(_:)), payload: context))
                        menu.addItem(contextMenuItem(title: L10n.text("Translate…", "翻译…"), command: .translateSelection,
                            action: #selector(translateContext(_:)), payload: context))
                    }
                    if document.canAddAnnotations {
                        for command in ShortcutCommand.allCases {
                            guard let type = command.annotationMarkupType else { continue }
                            menu.addItem(contextMenuItem(title: type.modeTitle, command: command,
                                action: #selector(markupContext(_:)), payload: (context, type)))
                        }
                        menu.addItem(contextMenuItem(title: L10n.text("Add Comment", "添加批注"), command: .addComment,
                            action: #selector(editContextComment(_:)), payload: context))
                    }
                }
            }
            showsCodex = image == nil && (context.selection != nil || page != nil)
        }
        if document.canCopyContents {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(contextMenuItem(title: L10n.text("Copy Area…", "框选复制…"), command: .copyArea,
                action: #selector(copyArea(_:)), payload: context))
            if surface == .pageMenu, page != nil {
                menu.addItem(contextMenuItem(title: ShortcutCommand.copyCurrentPageAsImage.menuTitle,
                    command: .copyCurrentPageAsImage, action: #selector(copyCurrentPageAsImage(_:)), payload: context))
            }
        }
        if showsCodex, document.canCopyContents, documentStore.appConfiguration.integrations.codexEnabled {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(contextMenuItem(title: context.selection == nil ? L10n.text("Send Page Image to Codex", "发送页面图像到 Codex") : L10n.text("Send Selection to Codex", "发送所选文本到 Codex"),
                command: .sendContextToCodex, action: #selector(sendContextToCodex(_:)), payload: context))
        }
        documentStore.appConfiguration.arrange(menu, for: surface)
        return menu.items.isEmpty ? nil : menu
    }

    private func selectedText(at point: CGPoint, on page: PDFPage) -> PDFSelection? {
        if let selection = pdfView.currentSelection as? MathPDFSelection {
            guard selection.rects(on: page).contains(where: { $0.insetBy(dx: -2, dy: -2).contains(point) }) else { return nil }
            return selection.copy() as? PDFSelection
        }
        guard let selection = pdfView.currentSelection, selection.pages.contains(where: { $0 === page }),
              selection.selectionsByLine().contains(where: {
                  $0.pages.contains(where: { $0 === page }) && $0.bounds(for: page).insetBy(dx: -2, dy: -2).contains(point)
              }) else { return nil }
        return selection.copy() as? PDFSelection
    }

    private func isCurrent(_ context: MenuContext) -> Bool {
        activeSessionID == context.sessionID && pdfView.document === context.document
    }

    private func linkAnnotation(on page: PDFPage, at point: CGPoint) -> PDFAnnotation? {
        page.annotations.last { $0.type == "Link" && $0.bounds.contains(point) }
    }

    // Resolve without building a menu, which would change the selection and focus.
    fileprivate func contextAction(_ command: ShortcutCommand, at point: NSPoint) -> (() -> Void)? {
        guard let sessionID = activeSessionID, let document = pdfView.document, !document.isLocked,
              documentStore.loadedPDFDocument(for: sessionID) === document else { return nil }
        switch command {
        case .copySelection:
            guard document.canCopyContents, let selection = pdfView.currentSelection,
                  selection.pages.first?.document === document, HighlightService.selectionContainsText(selection) else { return nil }
            return { self.pdfView.copy(nil) }
        case .copyArea:
            guard document.canCopyContents else { return nil }
            return beginAreaCopy
        case .copySnippet, .chooseHighlightColor:
            let selected = selectedMark
            let hit = selected == nil ? annotationHit(at: point) : nil
            guard let group = selected?.group ?? hit?.group else { return nil }
            if command == .copySnippet {
                guard document.canCopyContents else { return nil }
                return {
                    self.dismissColorTools()
                    self.copyText(group.snippet)
                }
            }
            guard document.canAddAnnotations, !documentStore.appConfiguration.commandLayout[.colorMenu].isEmpty,
                  let line = selected?.line ?? hit?.annotation, let page = line.page else { return nil }
            return {
                let context = MenuContext(sessionID: sessionID, document: document, page: page, group: group)
                let menu = self.documentStore.appConfiguration.highlightColorMenu(
                    for: group.color, appearance: self.pdfView.effectiveAppearance, target: self,
                    action: #selector(ReaderAnnotationInteractionController.changeContextColor(_:)), context: context
                )
                let bounds = self.pdfView.convert(line.bounds, from: page)
                menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self.pdfView)
            }
        case .copyImage, .openLink, .copyLink:
            let location = pdfView.convert(point, from: nil)
            guard pdfView.visibleRect.contains(location), let page = pdfView.page(for: location, nearest: false) else { return nil }
            let pagePoint = pdfView.convert(location, to: page)
            if command == .copyImage {
                guard document.canCopyContents, let image = PDFEmbeddedImageService.region(at: pagePoint, on: page) else { return nil }
                return { self.copyRegion(image) }
            }
            guard let link = linkAnnotation(on: page, at: pagePoint) else { return nil }
            if let url = (link.action as? PDFActionURL)?.url ?? link.url {
                if command == .openLink { return { self.openExternalLink(url) } }
                guard document.canCopyContents else { return nil }
                return { self.copyText(url.absoluteString) }
            }
            guard command == .openLink, let destination = ReferenceLinkDestination.resolve(link),
                  destination.page?.document === document else { return nil }
            return { _ = self.pdfView.onInternalLinkNavigationRequested?(destination) }
        default:
            guard let index = ShortcutCommand.highlightColors.firstIndex(of: command), document.canAddAnnotations,
                  let group = selectedMark?.group ?? annotationHit(at: point)?.group else { return nil }
            return { self.changeColor(at: index, for: group, in: sessionID) }
        }
    }

    func activateAnnotation(at click: ReaderPDFView.AnnotationClick) -> Bool {
        guard pdfView.document?.canAddAnnotations == true,
              let hit = annotationHit(on: click.page, at: click.point) else { return false }
        let event = click.event
        onFocusRequested?()
        if event.clickCount == 2 || hit.isCommentIcon {
            presentCommentEditor(for: hit.group)
        } else if event.clickCount == 1, event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty {
            if let link = linkAnnotation(on: click.page, at: click.point),
               let url = (link.action as? PDFActionURL)?.url ?? link.url {
                openExternalLink(url)
            } else {
                showColorTools(for: hit.annotation)
            }
        } else {
            return false
        }
        return true
    }

    private var selectedMark: (sessionID: UUID, group: DocumentHighlightGroup, line: PDFAnnotation)? {
        guard let id = activeSessionID, let line = markedLine, let page = line.page,
              let document = pdfView.document, document === page.document, document.canAddAnnotations,
              documentStore.loadedPDFDocument(for: id) === document,
              let group = documentStore.annotationGroup(containing: line, for: id) else { return nil }
        return (id, group, line)
    }

    private func showColorTools(for line: PDFAnnotation) {
        guard let hostView else { return }
        clearPreview()
        markedLine = line
        let bar = HighlightToolsView()
        bar.onSelect = { [weak self] index in
            guard let self, let target = self.selectedMark else { return }
            self.changeColor(at: index, for: target.group, in: target.sessionID)
        }
        bar.onCopy = { [weak self] in
            guard let self, let target = self.selectedMark, self.pdfView.document?.canCopyContents == true else { return }
            self.dismissColorTools()
            self.copyText(target.group.snippet)
        }
        bar.onComment = { [weak self] in
            guard let self, let target = self.selectedMark else { return }
            self.presentCommentEditor(for: target.group)
        }
        bar.onDelete = { [weak self] in
            guard let self, let target = self.selectedMark else { return }
            self.dismissColorTools()
            _ = self.documentStore.removeHighlightGroup(target.group, in: target.sessionID)
        }
        colorTools = bar
        hostView.addSubview(bar)
        refreshColorTools()
    }

    func refreshColorTools() {
        guard let bar = colorTools else { return }
        guard let target = selectedMark, let document = pdfView.document else { dismissColorTools(); return }
        let config = documentStore.appConfiguration
        bar.display(group: target.group, preferences: config.annotations.highlights,
                    canCopy: document.canCopyContents, usesGlass: config.layout.usesGlass)
        positionColorTools()
    }

    private func positionColorTools() {
        guard let bar = colorTools else { return }
        guard let line = markedLine, let page = line.page, page.document === pdfView.document,
              let hostView else { dismissColorTools(); return }
        let viewport = hostView.convert(pdfView.visibleRect, from: pdfView).intersection(hostView.bounds).insetBy(dx: 6, dy: 6)
        let mark = hostView.convert(pdfView.convert(line.bounds, from: page), from: pdfView)
        guard !viewport.isEmpty, viewport.intersects(mark) else { dismissColorTools(); return }
        let height = bar.intrinsicContentSize.height, width = min(viewport.width, bar.intrinsicContentSize.width)
        let x = min(max(mark.midX - width / 2, viewport.minX), viewport.maxX - width)
        let top = mark.maxY + 7
        let y = top + height <= viewport.maxY ? top : max(viewport.minY, mark.minY - height - 7)
        bar.frame = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    @discardableResult
    func dismissColorTools() -> Bool {
        guard let bar = colorTools else { return false }
        bar.removeFromSuperview()
        colorTools = nil
        markedLine = nil
        return true
    }

    func dismissColorToolsIfOutside(_ event: NSEvent) {
        guard let bar = colorTools else { return }
        if event.window !== bar.window || !bar.bounds.contains(bar.convert(event.locationInWindow, from: nil)) {
            dismissColorTools()
        }
    }

    @discardableResult
    func addOrEditComment(at point: NSPoint? = nil) -> Bool {
        guard pdfView.document?.canAddAnnotations == true else { return false }
        if let target = selectedMark {
            presentCommentEditor(for: target.group)
            return true
        }
        if let createdGroup = onCreateMarkupRequested?(.highlight) {
            presentCommentEditor(for: createdGroup)
            return true
        }
        if let pointInWindow = point ?? hostView?.window?.mouseLocationOutsideOfEventStream,
           let group = annotationHit(at: pointInWindow)?.group {
            presentCommentEditor(for: group)
            return true
        }
        guard point == nil else { return false }
        if let hoveredGroup {
            presentCommentEditor(for: hoveredGroup)
            return true
        }
        if let lastHoveredGroup,
           let lastHoveredAt,
           Date().timeIntervalSince(lastHoveredAt) < 0.45 {
            presentCommentEditor(for: lastHoveredGroup)
            return true
        }
        return false
    }

    private func presentCommentEditor(for group: DocumentHighlightGroup) {
        dismissColorTools()
        if let panel = commentEditorPanel, presentedGroup?.groupID == group.groupID {
            cancelPendingPreview()
            cancelPendingHide()
            panel.beginEditing()
            return
        }
        clearPreview()
        dismissCommentEditor()

        showCommentCard(for: group, editing: true)
    }

    private func showCommentCard(for group: DocumentHighlightGroup, editing: Bool) {
        guard let session = activeSession(), let hostView, let document = pdfView.document,
              !editing || document.canAddAnnotations else { return }

        let editor = AnnotationCommentEditorViewController(group: group)
        editor.cardView.usesGlass = documentStore.appConfiguration.layout.usesGlass
        editor.onSave = { [weak self] comment in
            guard let self else { return }
            _ = self.documentStore.updateComment(
                comment,
                forHighlightGroup: group.groupID,
                in: session.id
            )
            self.dismissCommentEditor()
        }
        editor.onCancel = { [weak self] in
            self?.dismissCommentEditor()
        }

        let panel = AnnotationCommentPanel(editor: editor)
        if !document.canAddAnnotations { editor.cardView.onPress = nil }
        panel.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.isPointerOverCard = hovered
            if hovered {
                self.cancelPendingHide()
            } else {
                self.schedulePreviewHide()
            }
        }
        panel.onBeginEditing = { [weak self] in
            self?.cancelPendingPreview()
            self?.cancelPendingHide()
            self?.onFocusRequested?()
        }
        panel.onClose = { [weak self] in
            self?.commentEditorPanel = nil
            self?.presentedGroup = nil
            self?.isPointerOverCard = false
        }
        commentEditorPanel = panel
        presentedGroup = group
        panel.show(relativeTo: commentAnchorRect(for: group), of: hostView, editing: editing)
    }

    func dismissCommentEditor() {
        let panel = commentEditorPanel
        commentEditorPanel = nil
        presentedGroup = nil
        isPointerOverCard = false
        panel?.close()
    }

    @discardableResult
    func removeHighlightUnderCursor(at point: NSPoint? = nil) -> Bool {
        if let target = selectedMark {
            dismissColorTools()
            return documentStore.removeHighlightGroup(target.group, in: target.sessionID)
        }
        guard let session = activeSession(),
              let window = pdfView.window,
              let group = annotationHit(at: point ?? window.mouseLocationOutsideOfEventStream)?.group,
              documentStore.removeHighlightGroup(group, in: session.id) else { return false }
        clearPreview()
        pdfView.needsDisplay = true
        return true
    }

    func showFocusPulse(for group: DocumentHighlightGroup) {
        focusHideWorkItem?.cancel()
        pendingFocusToken += 1
        let token = pendingFocusToken
        let anchor = anchorRect(for: group)

        guard anchor.isNull == false, anchor.isEmpty == false else {
            focusPulseView.isHidden = true
            return
        }

        focusPulseView.fillColor = NightModeStyle.highlightColor(for: group.color, appearance: pdfView.effectiveAppearance)
            .withAlphaComponent(0.28)
        focusPulseView.frame = anchor.insetBy(dx: -2, dy: -1)
        focusPulseView.alphaValue = 1
        focusPulseView.isHidden = false

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pendingFocusToken == token else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.22
                    self.focusPulseView.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated {
                        guard self.pendingFocusToken == token else { return }
                        self.focusPulseView.isHidden = true
                        self.focusPulseView.alphaValue = 1
                    }
                }
            }
        }
        focusHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: workItem)
    }

    func clearPreview() {
        dismissColorTools()
        cancelPendingPreview()
        cancelPendingHide()
        hidePreviewKeepingHoverMemory()
    }

    func sessionDidChange() {
        clearPreview()
        dismissCommentEditor()
        lastHoveredGroup = nil
        lastHoveredAt = nil
        commentIconOverlay.icons = []
        commentIconOverlay.removeFromSuperview()
    }

    private func activeSession() -> DocumentSession? {
        guard let activeSessionID,
              let session = documentStore.session(for: activeSessionID) else { return nil }
        return session
    }

    private func annotationHit(at pointInWindow: NSPoint) -> HighlightAnnotationHit? {
        let pointInPDF = pdfView.convert(pointInWindow, from: nil)
        guard pdfView.bounds.contains(pointInPDF),
              let page = pdfView.page(for: pointInPDF, nearest: false) else { return nil }
        return annotationHit(on: page, at: pdfView.convert(pointInPDF, to: page))
    }

    private func annotationHit(on page: PDFPage, at pointOnPage: NSPoint) -> HighlightAnnotationHit? {
        guard let session = activeSession(), !session.isBlank,
              let document = pdfView.document, page.document === document else { return nil }
        let commentAnnotation = pdfView.commentIcons.annotation(at: pointOnPage, on: page)
        guard let annotation = commentAnnotation ?? HighlightService.highlightAnnotation(at: pointOnPage, on: page),
              let group = documentStore.annotationGroup(containing: annotation, for: session.id) else {
            return nil
        }
        return HighlightAnnotationHit(annotation: annotation, group: group, isCommentIcon: commentAnnotation != nil)
    }

    private func refreshCommentIcons() {
        guard let documentView = pdfView.documentView else {
            commentIconOverlay.removeFromSuperview()
            return
        }
        if commentIconOverlay.superview !== documentView {
            commentIconOverlay.removeFromSuperview()
            // autoresizingMask keeps the frame in sync with documentView afterwards.
            commentIconOverlay.frame = documentView.bounds
            documentView.addSubview(commentIconOverlay)
        }
        // PDFKit may append page views after installing the overlay. Keep dots
        // above those pages when asynchronous layout finishes.
        if documentView.subviews.last !== commentIconOverlay {
            documentView.addSubview(commentIconOverlay, positioned: .above, relativeTo: nil)
        }
        Self.hideNativeCommentIcons(in: documentView)

        let appearance = pdfView.effectiveAppearance
        let pages = commentIconPages()
        pdfView.commentIcons.retainPages(pages)
        commentIconOverlay.icons = pages.flatMap { page in
            pdfView.commentIcons.frames(on: page).map { annotation, pageRect in
                let inPDF = pdfView.convert(pageRect, from: page)
                let inOverlay = commentIconOverlay.convert(inPDF, from: pdfView)
                let color = NightModeStyle.highlightColor(
                    for: HighlightColor(pdfColor: annotation.color),
                    appearance: appearance
                )
                return (inOverlay, color)
            }
        }
    }

    private func commentIconPages() -> [PDFPage] {
        guard let document = pdfView.document else { return [] }
        guard pdfView.displayMode == .singlePageContinuous || pdfView.displayMode == .twoUpContinuous else {
            return pdfView.visiblePages
        }
        // During a scroll, visiblePages can still describe the previous page views.
        // Resolve the viewport edges against PDFKit's document geometry instead.
        let bounds = pdfView.bounds
        let indices = [
            NSPoint(x: bounds.minX, y: bounds.minY),
            NSPoint(x: bounds.maxX, y: bounds.minY),
            NSPoint(x: bounds.minX, y: bounds.maxY),
            NSPoint(x: bounds.maxX, y: bounds.maxY),
        ].compactMap { pdfView.page(for: $0, nearest: true) }.map { document.index(for: $0) }
        guard let first = indices.min(), let last = indices.max() else { return [] }
        return (first...last).compactMap { document.page(at: $0) }
    }

    /// PDFKit's native comment badges are the only image-bearing image views under documentView.
    private static func hideNativeCommentIcons(in root: NSView) {
        var pending = [root]
        while let view = pending.popLast() {
            if let imageView = view as? NSImageView, imageView.image != nil, imageView.isHidden == false {
                imageView.isHidden = true
            }
            pending.append(contentsOf: view.subviews)
        }
    }

    private func commentAnchorRect(for group: DocumentHighlightGroup) -> NSRect {
        let owner = group.records.first { CommentIconPlacement.isCommentOwner($0.annotation) }
            ?? group.records.first
        guard let hostView, let annotation = owner?.annotation, let page = annotation.page else {
            return anchorRect(for: group)
        }
        let bounds = pdfView.convert(pdfView.commentIcons.bounds(for: annotation), from: page)
        return hostView.convert(bounds, from: pdfView)
    }

    private func anchorRect(for group: DocumentHighlightGroup) -> NSRect {
        guard let hostView else { return .zero }
        if let selection = group.primarySelection,
           let page = selection.pages.first {
            let boundsInPDF = pdfView.convert(selection.bounds(for: page), from: page)
            return hostView.convert(boundsInPDF, from: pdfView)
        }
        if let record = group.records.first,
           let page = record.annotation.page {
            let boundsInPDF = pdfView.convert(record.annotation.bounds, from: page)
            return hostView.convert(boundsInPDF, from: pdfView)
        }
        return NSRect(x: hostView.bounds.midX, y: hostView.bounds.midY, width: 1, height: 1)
    }

    private func contextMenuItem(title: String, command: ShortcutCommand,
                                 action: Selector, payload: Any) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = payload
        if action == #selector(copyContext(_:)) {
            item.keyEquivalent = "c"
            item.keyEquivalentModifierMask = [.command]
        }
        return item.bind(command)
    }

    @objc
    private func copyContext(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext, context.document.canCopyContents else { return }
        if let group = context.group {
            copyText(group.snippet)
        } else if isCurrent(context), let selection = context.selection {
            // Preserve PDFKit's text and rich-text clipboard formats while copying the captured selection.
            let previous = pdfView.currentSelection
            pdfView.currentSelection = selection
            pdfView.copy(sender)
            pdfView.currentSelection = previous
        }
    }

    @objc
    private func copyAsLaTeX(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext, isCurrent(context),
              let selection = context.selection else { return }
        pdfView.copyAsLaTeX(selection)
    }

    @objc
    private func markupContext(_ sender: NSMenuItem) {
        guard let (context, type) = sender.representedObject as? (MenuContext, AnnotationMarkupType),
              isCurrent(context), context.document.canAddAnnotations, let selection = context.selection else { return }
        pdfView.currentSelection = selection
        _ = onCreateMarkupRequested?(type)
    }

    @objc
    private func editContextComment(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext,
              isCurrent(context), context.document.canAddAnnotations else { return }
        if let group = context.group {
            presentCommentEditor(for: group)
        } else if let selection = context.selection {
            pdfView.currentSelection = selection
            if let group = onCreateMarkupRequested?(.highlight) { presentCommentEditor(for: group) }
        }
    }

    @objc
    private func changeContextColor(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext,
              isCurrent(context), context.document.canAddAnnotations, let group = context.group else { return }
        changeColor(at: sender.tag, for: group, in: context.sessionID)
    }

    private func changeColor(at index: Int, for group: DocumentHighlightGroup, in sessionID: UUID) {
        dismissColorTools()
        let color = documentStore.appConfiguration.annotations.highlights.colors[index]
        documentStore.selectHighlightColor(at: index)
        documentStore.updateHighlightColor(color, forHighlightGroup: group.groupID, in: sessionID,
                                           appearance: pdfView.effectiveAppearance)
    }

    @objc
    private func translateContext(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext,
              isCurrent(context), context.document.canCopyContents, let selection = context.selection else { return }
        onTranslateSelectionRequested?(selection)
    }

    @objc
    private func openContextURL(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openExternalLink(url)
    }

    private func openExternalLink(_ url: URL) {
        if !openURL(url) { NSSound.beep() }
    }

    @objc
    private func copyLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        copyText(url.absoluteString)
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc
    private func openInternalLink(_ sender: NSMenuItem) {
        guard let (context, destination) = sender.representedObject as? (MenuContext, PDFDestination),
              isCurrent(context) else { return }
        _ = pdfView.onInternalLinkNavigationRequested?(destination)
    }

    @objc
    private func copyArea(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext,
              isCurrent(context), context.document.canCopyContents else { return }
        beginAreaCopy()
    }

    private func beginAreaCopy() {
        clearPreview()
        dismissCommentEditor()
        pdfView.areaSelectionOverlay?.begin(in: pdfView)
    }

    @objc
    private func copyImage(_ sender: NSMenuItem) {
        guard let region = sender.representedObject as? PDFEmbeddedImageService.Region else { return }
        copyRegion(region)
    }

    private func copyRegion(_ region: PDFEmbeddedImageService.Region) {
        guard region.page.document?.canCopyContents != false, let image = region.image() else {
            NSSound.beep()
            return
        }
        if PDFPageImageService.copyToPasteboard(image) == false { NSSound.beep() }
    }

    @objc
    private func copyCurrentPageAsImage(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext, context.document.canCopyContents,
              let page = context.page else { return }
        PDFPageImageService.copyToPasteboard(PDFPageImageService.image(from: page))
    }

    @objc
    private func sendContextToCodex(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext, isCurrent(context), context.document.canCopyContents,
              documentStore.appConfiguration.integrations.codexEnabled else { return }
        if let text = context.selection?.string.map(PDFTextSanitizer.sanitize), !text.isEmpty {
            onSendSelectionToCodexRequested?(text)
        } else if let page = context.page {
            let index = context.document.index(for: page)
            guard index != NSNotFound else { return }
            onSendPageImageToCodexRequested?(PDFPageImageService.image(from: page), index + 1)
        }
    }

    @objc
    private func removeContextHighlight(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? MenuContext, isCurrent(context),
              context.document.canAddAnnotations, let group = context.group,
              documentStore.removeHighlightGroup(group, in: context.sessionID) else { return }
        clearPreview()
        dismissCommentEditor()
        pdfView.needsDisplay = true
    }

    private func cancelPendingPreview() {
        previewShowWorkItem?.cancel()
        previewShowWorkItem = nil
    }

    private func cancelPendingHide() {
        previewHideWorkItem?.cancel()
        previewHideWorkItem = nil
    }

    private func schedulePreviewHide() {
        guard commentEditorPanel?.editor.isEditing != true, isPointerOverCard == false else { return }
        cancelPendingPreview()
        guard previewHideWorkItem == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.previewHideWorkItem = nil
                guard self.isPointerOverCard == false, self.commentEditorPanel?.editor.isEditing != true else { return }
                self.hidePreviewKeepingHoverMemory()
            }
        }
        previewHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: workItem)
    }

    private func hidePreviewKeepingHoverMemory() {
        hoveredAnnotation = nil
        hoveredGroup = nil
        if commentEditorPanel?.editor.isEditing == false { dismissCommentEditor() }
    }

    var testingCommentPanel: AnnotationCommentPanel? { commentEditorPanel }
}

final class CommentIconOverlayView: NSView {
    var icons: [(frame: NSRect, color: NSColor)] = [] {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    // Frames are converted into this view, independently of PDFKit's orientation.
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        for icon in icons where icon.frame.intersects(dirtyRect) {
            let rect = icon.frame.insetBy(dx: 0.4, dy: 0.4)
            icon.color.setFill()
            NSColor.white.withAlphaComponent(0.92).setStroke()
            let path = NSBezierPath(ovalIn: rect)
            path.lineWidth = 1
            path.fill()
            path.stroke()
        }
    }
}

private struct HighlightAnnotationHit {
    let annotation: PDFAnnotation
    let group: DocumentHighlightGroup
    let isCommentIcon: Bool
}

private final class AnnotationFocusPulseView: NSView {
    var fillColor: NSColor = HighlightColor.default.nsColor {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
    }
}
