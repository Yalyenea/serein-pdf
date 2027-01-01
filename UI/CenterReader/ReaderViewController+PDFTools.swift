import AppKit
import PDFKit

extension ReaderViewController {
    var canEditPDF: Bool {
        guard let session = targetSession(), session.id == displayedSessionID, !session.isBlank,
              !presentationOverlay.isPresentationEnabled, let document = pdfView.document else { return false }
        return document.canAddAnnotations && document.pageCount > 0
    }

    func editPDF(with tool: PDFMarkupTool? = nil) {
        guard canEditPDF, let id = displayedSessionID else { return }
        if isAllPagesOverviewActive { setAllPagesOverviewActive(false) }
        if pdfEditor == nil {
            exitHighlightMode()
            referencePreview.close()
            annotationInteraction.clearPreview()
            annotationInteraction.dismissCommentEditor()
            pdfContainerView.pageCounterView.cancelEditing(restoreFocus: false)
            pdfContainerView.areaSelectionOverlay.cancel()
            pdfView.currentSelection = nil
            let editor = PDFEditorOverlay(reader: self, sessionID: id)
            pdfEditor = editor
            pdfContainerView.addSubview(editor, positioned: .above, relativeTo: pdfView)
            pdfContainerView.addSubview(editor.strip)
            syncReadingFocusAvailability()
            syncPDFTools()
            view.window?.makeFirstResponder(editor)
        }
        if let tool { pdfEditor?.choose(tool) }
    }

    func endPDFEditing() {
        guard let editor = pdfEditor else { return }
        let focused = (view.window?.firstResponder as? NSView)?.isDescendant(of: editor) == true
        guard editor.finishText() else { return }
        pdfEditor = nil
        editor.finish()
        syncPDFTools()
        syncReadingFocusAvailability()
        if focused { view.window?.makeFirstResponder(pdfView) }
    }

    func canPerformPDFCommand(_ command: ShortcutCommand) -> Bool {
        pdfAction(for: command) != nil
    }

    func performPDFCommand(_ command: ShortcutCommand) {
        pdfAction(for: command)?()
    }

    private func pdfAction(for command: ShortcutCommand) -> (@MainActor () -> Void)? {
        if let organizer = overviewGridView.organizer,
           let action = PDFPageOrganizer.Command.allCases.first(where: { $0.shortcut == command }),
           organizer.isEnabled(action) {
            return { organizer.perform(action) }
        }
        guard let editor = pdfEditor, canEditPDF else { return nil }
        switch command {
        case .editPDFText where editor.selected?.markupTool == .text && editor.draft == nil:
            return editor.editText
        case .pdfStyle where editor.styleTool != .image:
            return { editor.showInspector(from: nil) }
        case .deletePDFObject where editor.selected != nil && editor.draft == nil:
            return editor.deleteSelection
        case .finishPDFEditing:
            return endPDFEditing
        default: return nil
        }
    }

    func syncPDFTools() {
        guard isViewLoaded else { return }
        if isAllPagesOverviewActive { overviewGridView.syncBrowsingTools(for: self) }
        overviewGridView.organizer?.refresh()
        let preferences = documentStore.appConfiguration.layout.pdfToolbar
        let show = pdfEditor == nil && isFocusedReader && preferences.isVisible(usingTools: false)
            && pdfView.document != nil && !presentationOverlay.isPresentationEnabled && !isAllPagesOverviewActive
        if show {
            if readingTools == nil {
                let strip = makeReadingTools()
                readingTools = strip
                pdfContainerView.addSubview(strip)
            }
            readingTools?.setEditingEnabled(canEditPDF)
            readingTools?.refresh()
        } else {
            readingTools?.removeFromSuperview()
            readingTools = nil
        }
        pdfEditor?.refresh()
        layoutPDFTools()
    }

    private func makeReadingTools() -> PDFToolStrip {
        let strip = PDFToolStrip(identifier: "readingTools", surface: .readingToolbar, store: documentStore)
        strip.button("tools.find", .findInDocument) { [weak self] _ in self?.showFindBar(scope: .currentDocument) }
        strip.button("tools.zoomOut", .zoomOut) { [weak self] _ in self?.zoomOut() }
        strip.button("tools.zoomIn", .zoomIn) { [weak self] _ in self?.zoomIn() }
        strip.button("tools.width", .fitWidth) { [weak self] _ in self?.fitToWidth() }
        strip.divider()
        strip.button("tools.highlight", .highlightSelection) { [weak self] _ in
            guard let self else { return }
            if self.isAnnotationModeEnabled { self.exitHighlightMode() }
            else { self.triggerAnnotationShortcut(.highlight) }
        }
        strip.button("tools.edit", .editPDF) { [weak self] _ in
            self?.editPDF()
        }
        strip.button("tools.organize", .organizePages) { [weak self] _ in
            self?.organizePages()
        }
        strip.button("tools.merge", .mergePDFs) { [weak self] _ in
            guard let self, let window = self.view.window else { return }
            PDFMergeController.present(in: window, store: self.documentStore, windowID: self.windowID)
        }
        strip.divider()
        for tool in PDFMarkupTool.allCases {
            strip.button("tools.\(tool.rawValue)", tool.command) { [weak self] _ in self?.editPDF(with: tool) }
        }
        return strip
    }

    func layoutPDFTools() {
        defer { pdfEditor?.positionTextView() }
        guard let strip = pdfEditor?.strip ?? readingTools, !strip.isHidden else { return }
        var area = pdfContainerView.bounds
        let controls = (view.window?.windowController as? MainWindowController)?.topControlsInset(for: view) ?? 0
        if findBarView.isHidden { area.size.height -= controls }
        let edge = documentStore.appConfiguration.layout.pdfToolbar.edge
        if edge.isVertical, toolbarOutlineRail.intersects(area) {
            if edge == .left, toolbarOutlineRail.midX < area.midX {
                let inset = toolbarOutlineRail.maxX + 2
                area.origin.x += inset
                area.size.width -= inset
            } else if edge == .right, toolbarOutlineRail.midX > area.midX {
                area.size.width = toolbarOutlineRail.minX - 2
            }
        }
        let status = pdfContainerView.statusBar
        strip.dock(in: area, avoiding: status.isHidden ? nil : status.frame)
    }
}
