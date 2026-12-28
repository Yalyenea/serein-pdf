import PDFKit

extension DocumentStore {
    @discardableResult
    func editPages(_ action: PDFPageAction, for sessionID: UUID) throws -> IndexSet? {
        let owner = documentSessionID(for: sessionID)
        let document = try pdfDocument(for: owner)
        guard let index = sessions.firstIndex(where: { $0.id == owner }) else {
            throw DocumentStoreError.missingSession(sessionID)
        }
        guard document.allowsDocumentAssembly, !document.isLocked else {
            throw PDFToolError.restricted(sessions[index].title)
        }
        guard let change = try PDFPageEdit(action, in: document, after: sessions[index].edits.pageRevision) else { return nil }
        recordHighlightUndo(.pages(change), for: owner)
        return applyPageEdit(change, to: document, at: index, undo: false)
    }

    @discardableResult
    func applyPageEdit(_ edit: PDFPageEdit, to document: PDFDocument, at index: Int, undo: Bool) -> IndexSet {
        let sourceID = sessions[index].id
        let affected = Set(sessions.filter { documentSessionID(for: $0.id) == sourceID }.map(\.id))
        let mapping = edit.mapping(undo: undo)
        NotificationCenter.default.post(name: .pdfPagesWillChange, object: document, userInfo: [
            "mapping": mapping, DocumentStoreChange.sessionIDsUserInfoKey: affected
        ])
        edit.apply(to: document, undo: undo, mapping: mapping)
        sessions[index].edits.pageRevision = undo ? edit.previousRevision : edit.revision
        sessions[index].edits.dirtySince = sessions[index].isDirty ? (sessions[index].dirtySince ?? Date()) : nil
        sessions[index].annotationGeneration &+= 1
        let first = document.page(at: 0).map { ReadingPosition.pageTop(pageIndex: 0, pageBounds: $0.bounds(for: .cropBox)) }
        for i in sessions.indices where affected.contains(sessions[i].id) {
            let position = mapping.position(sessions[i].lastReadPosition, in: document)
            sessions[i].pageCount = document.pageCount
            sessions[i].firstPagePosition = first
            sessions[i].lastReadPosition = position
            sessions[i].currentPageIndex = position.pageIndex
            sessions[i].needsInitialReadingPosition = false
            sessions[i].searchCache.clear()
            sessions[i].annotationCache.clear()
            sessions[i].isAnnotationCacheLoaded = false
            sessions[i].isOutlineLoaded = false
            sessions[i].outlineTree = []
            persistReadingState(for: sessions[i])
        }
        invalidateSearchSnapshots(referencing: affected)
        notifyChange([.content, .annotations], sessionIDs: affected)
        for window in windowWorkspaces where !window.searchQuery.isEmpty && !window.referencedSessionIDs.isDisjoint(with: affected) {
            rebuildSearchIfNeeded(in: window.id)
        }
        return mapping.selection
    }

    func replaceMarkup(_ before: PDFAnnotation?, with after: PDFAnnotation?, on page: PDFPage, for sessionID: UUID) throws {
        guard before != nil || after != nil, after?.page == nil else { throw PDFToolError.staleDocument }
        try editMarkup(.markup(page: page, before: before, after: after), on: page, replacing: before, for: sessionID)
    }

    // Copying a reopened PDF stamp discards its appearance stream.
    func moveMarkup(_ mark: PDFAnnotation, to bounds: CGRect, on page: PDFPage, for sessionID: UUID) throws {
        guard mark.bounds != bounds else { return }
        guard !bounds.isEmpty, !bounds.isInfinite, bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.width.isFinite, bounds.height.isFinite else { throw PDFToolError.staleDocument }
        try editMarkup(.moveMarkup(mark, before: mark.bounds, after: bounds), on: page, replacing: mark, for: sessionID)
    }

    private func editMarkup(_ change: DocumentEdit, on page: PDFPage, replacing before: PDFAnnotation?, for sessionID: UUID) throws {
        let owner = documentSessionID(for: sessionID)
        guard let index = sessions.firstIndex(where: { $0.id == owner }),
              let document = loadedPDFDocument(for: owner), page.document === document,
              before == nil || page.annotations.contains(where: { $0 === before }) else { throw PDFToolError.staleDocument }
        guard document.allowsCommenting, !document.isLocked else {
            throw PDFToolError.restricted(sessions[index].title)
        }
        recordHighlightUndo(change, for: owner)
        applyEdit(change, to: document, at: index, undo: false)
    }
}
