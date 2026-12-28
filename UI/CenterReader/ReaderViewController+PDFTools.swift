import AppKit
import PDFKit

extension ReaderViewController {
    var canEditPDF: Bool {
        guard let session = targetSession(), session.id == displayedSessionID, !session.isBlank,
              !presentationOverlay.isPresentationEnabled, let document = pdfView.document else { return false }
        return !document.isLocked && document.allowsCommenting && document.pageCount > 0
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
            let edit = readingTools?.subviews.first { $0.identifier?.rawValue == "tools.edit" } as? ReaderCardButton
            edit?.isEnabled = canEditPDF
            readingTools?.refresh()
        } else {
            readingTools?.removeFromSuperview()
            readingTools = nil
        }
        pdfEditor?.refresh()
        layoutPDFTools()
    }

    private func makeReadingTools() -> PDFToolStrip {
        let strip = PDFToolStrip(identifier: "readingTools", store: documentStore)
        strip.button("tools.find", "magnifyingglass", L10n.text("Find", "查找")) { [weak self] _ in self?.showFindBar() }
        strip.button("tools.zoomOut", "minus.magnifyingglass", ShortcutCommand.zoomOut.menuTitle) { [weak self] _ in self?.zoomOut() }
        strip.button("tools.zoomIn", "plus.magnifyingglass", ShortcutCommand.zoomIn.menuTitle) { [weak self] _ in self?.zoomIn() }
        strip.button("tools.width", "arrow.left.and.right", ShortcutCommand.fitWidth.menuTitle) { [weak self] _ in self?.fitToWidth() }
        strip.divider()
        strip.button("tools.highlight", "highlighter", ShortcutCommand.highlightSelection.menuTitle) { [weak self] _ in
            guard let self else { return }
            if self.isAnnotationModeEnabled { self.exitHighlightMode() }
            else { self.triggerAnnotationShortcut(.highlight) }
        }
        strip.button("tools.edit", "pencil.and.outline", ShortcutCommand.editPDF.menuTitle) { [weak self] _ in
            self?.editPDF()
        }
        strip.button("tools.organize", "square.grid.2x2", ShortcutCommand.organizePages.menuTitle) { [weak self] _ in
            self?.organizePages()
        }
        strip.button("tools.merge", "doc.on.doc", ShortcutCommand.mergePDFs.menuTitle) { [weak self] _ in
            guard let self, let window = self.view.window else { return }
            PDFMergeController.present(in: window, store: self.documentStore, windowID: self.windowID)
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
