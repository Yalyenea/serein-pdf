import AppKit
import Foundation
import PDFKit

extension DocumentStore {
    func annotationSections(in windowID: UUID) -> [DocumentHighlightSection] {
        guard let activeID = activeSessionID(in: windowID) else { return [] }
        let sessionID = documentSessionID(for: activeID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return [] }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        guard let refreshedSessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return [] }
        let grouped = Dictionary(grouping: sessions[refreshedSessionIndex].annotationCache.groups) { $0.pageIndex }
        return grouped
            .keys
            .sorted()
            .map { pageIndex in
                DocumentHighlightSection(
                    pageIndex: pageIndex,
                    highlights: grouped[pageIndex, default: []]
                        .sorted { lhs, rhs in
                            let lhsDate = lhs.createdAt ?? .distantPast
                            let rhsDate = rhs.createdAt ?? .distantPast
                            if lhsDate != rhsDate {
                                return lhsDate < rhsDate
                            }
                            return lhs.groupID < rhs.groupID
                        }
                )
            }
    }

    func annotationGroups(for sessionID: UUID) -> [DocumentHighlightGroup] {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return [] }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        return sessions.first(where: { $0.id == sessionID })?.annotationCache.groups ?? []
    }

    func annotationGroup(
        containing annotation: PDFAnnotation,
        for sessionID: UUID
    ) -> DocumentHighlightGroup? {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return nil }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        guard let refreshedIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return nil }
        return sessions[refreshedIndex].annotationCache.group(containing: annotation)
    }

    @discardableResult
    func removeHighlightGroup(
        _ group: DocumentHighlightGroup,
        in sessionID: UUID,
        now: Date = Date()
    ) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let document = loadedPDFDocument(for: sessionID),
              group.records.allSatisfy({ $0.annotation.page?.document === document }) else { return false }

        HighlightService.removeHighlights(group.records, in: document)
        noteHighlightsRemoved(group.records, for: sessionID, now: now)
        return true
    }

    func hasHighlights(for sessionID: UUID) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return false }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        return sessions.first(where: { $0.id == sessionID })?.annotationCache.groups.isEmpty == false
    }

    func setDirty(_ isDirty: Bool, for sessionID: UUID, now: Date = Date()) {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[sessionIndex].isDirty != isDirty else { return }

        if isDirty {
            markAnnotationsDirty(for: sessionIndex, now: now)
        } else {
            sessions[sessionIndex].edits.markSaved()
            prunePDFDocumentCache()
        }
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: isDirty ? nil : [])
    }

    func noteHighlightsAdded(_ records: [HighlightAnnotationRecord], for sessionID: UUID, now: Date = Date()) {
        let sessionID = documentSessionID(for: sessionID)
        guard records.isEmpty == false,
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        recordHighlightUndo(.added(records), for: sessionID)
        markAnnotationsDirty(for: sessionIndex, now: now)
        upsertCachedAnnotationGroups(from: records, for: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: IndexSet(records.map(\.pageIndex)))
    }

    func noteHighlightsRemoved(_ records: [HighlightAnnotationRecord], for sessionID: UUID, now: Date = Date()) {
        let sessionID = documentSessionID(for: sessionID)
        guard records.isEmpty == false,
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        recordHighlightUndo(.removed(records), for: sessionID)
        markAnnotationsDirty(for: sessionIndex, now: now)
        removeCachedAnnotationGroups(for: records, from: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: IndexSet(records.map(\.pageIndex)))
    }

    @discardableResult
    func updateComment(_ comment: String, forHighlightGroup groupID: String, in sessionID: UUID, now: Date = Date()) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return false }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
              let group = sessions[sessionIndex].annotationCache.groups.first(where: { $0.groupID == groupID }),
              HighlightService.updateComment(comment, for: group.records) else { return false }

        markAnnotationsDirty(for: sessionIndex, now: now)
        upsertCachedAnnotationGroups(from: group.records, for: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: IndexSet(group.records.map(\.pageIndex)))
        return true
    }

    @discardableResult
    func updateHighlightColor(
        _ color: HighlightColor,
        forHighlightGroup groupID: String,
        in sessionID: UUID,
        now: Date = Date()
    ) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return false }
        ensureAnnotationCacheLoaded(for: sessionIndex)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
              let group = sessions[sessionIndex].annotationCache.groups.first(where: { $0.groupID == groupID }),
              HighlightService.updateColor(
                NightModeStyle.highlightColor(for: color),
                for: group.records
              ) else { return false }

        markAnnotationsDirty(for: sessionIndex, now: now)
        upsertCachedAnnotationGroups(from: group.records, for: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: IndexSet(group.records.map(\.pageIndex)))
        return true
    }

    func recordHighlightUndo(_ operation: DocumentEdit, for sessionID: UUID) {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[sessionIndex].undoStack.append(operation)
        sessions[sessionIndex].redoStack.removeAll()
        trimUndoStack(for: sessionIndex)
    }

    func hasUndoableHighlight(for sessionID: UUID) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return false }
        return session.undoStack.isEmpty == false
    }

    func hasRedoableHighlight(for sessionID: UUID) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return false }
        return session.redoStack.isEmpty == false
    }

    @discardableResult
    func undoLastHighlight(for sessionID: UUID) -> Bool {
        replayEdit(for: sessionID, undo: true)
    }

    @discardableResult
    func redoLastHighlight(for sessionID: UUID) -> Bool {
        replayEdit(for: sessionID, undo: false)
    }

    private func replayEdit(for sessionID: UUID, undo: Bool) -> Bool {
        let owner = documentSessionID(for: sessionID)
        guard let document = loadedPDFDocument(for: owner),
              let index = sessions.firstIndex(where: { $0.id == owner }) else { return false }
        let edit: DocumentEdit
        if undo {
            guard let last = sessions[index].undoStack.popLast() else { return false }
            edit = last
            sessions[index].redoStack.append(last)
        } else {
            guard let last = sessions[index].redoStack.popLast() else { return false }
            edit = last
            sessions[index].undoStack.append(last)
        }
        applyEdit(edit, to: document, at: index, undo: undo)
        return true
    }

    func applyEdit(_ edit: DocumentEdit, to document: PDFDocument, at index: Int, undo: Bool) {
        let pages: IndexSet?
        switch edit {
        case .pages(let change):
            applyPageEdit(change, to: document, at: index, undo: undo)
            return
        case .markup(let page, let before, let after):
            pages = [document.index(for: page)]
            if let old = undo ? after : before { page.removeAnnotation(old) }
            if let new = undo ? before : after {
                page.addAnnotation(new)
                if new.markupTool == .text { sessions[index].needsFullTextWrite = true }
            }
        case .moveMarkup(let mark, let before, let after):
            pages = mark.page.map { [document.index(for: $0)] }
            mark.bounds = undo ? before : after
            if mark.markupTool == .text { sessions[index].needsFullTextWrite = true }
        case .added(let records), .removed(let records):
            pages = IndexSet(records.map(\.pageIndex))
            let adding: Bool
            if case .added = edit { adding = !undo } else { adding = undo }
            if adding {
                HighlightService.reinsertHighlights(records, in: document)
                upsertCachedAnnotationGroups(from: records, for: index)
            } else {
                HighlightService.removeHighlights(records, in: document)
                removeCachedAnnotationGroups(for: records, from: index)
            }
        }
        markAnnotationsDirty(for: index, now: Date())
        notifyChange(.annotations, sessionIDs: [sessions[index].id], annotationPages: pages)
    }

    func saveAnnotations(for sessionID: UUID) throws {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[sessionIndex].isBlank == false else { return }
        guard sessions[sessionIndex].isDirty else { return }
        let document = try pdfDocument(for: sessionID)
        let url = sessions[sessionIndex].url
        if sessions[sessionIndex].hasPageChanges || sessions[sessionIndex].needsFullTextWrite {
            try editableCopyData(for: sessionID).write(to: url, options: .atomic)
        } else if !document.write(to: url) {
            throw DocumentStoreError.failedToSaveDocument(url)
        }
        sessions[sessionIndex].annotationGeneration &+= 1
        sessions[sessionIndex].edits.markSaved()
        sessions[sessionIndex].fileSnapshot = PDFFileSnapshot(url: sessions[sessionIndex].url)
        prunePDFDocumentCache()
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: [])
    }

    func currentPageImage(for sessionID: UUID) throws -> NSImage {
        let document = try pdfDocument(for: sessionID)
        guard let session = session(for: sessionID) else {
            throw DocumentStoreError.missingSession(sessionID)
        }
        guard let page = document.page(at: session.currentPageIndex) else {
            throw DocumentStoreError.unreadableDocument(session.url)
        }
        return PDFPageImageService.image(from: page)
    }

    func cleanCopyData(for sessionID: UUID) throws -> Data {
        let document = try pdfDocument(for: sessionID)
        return try CleanPDFService.cleanCopyData(from: document)
    }

    func writeCleanCopy(for sessionID: UUID, to url: URL) throws {
        let document = try pdfDocument(for: sessionID)
        try CleanPDFService.writeCleanCopy(from: document, to: url)
    }

    func prepareAutoSaveJobs(now: Date = Date()) -> (jobs: [AnnotationAutoSaveJob], errors: [URL: Error]) {
        var jobs: [AnnotationAutoSaveJob] = []
        var errors: [URL: Error] = [:]
        // The annotation autosave preference does not authorize page deletion
        // or reordering on disk. Keep structural edits pending until Save.
        for session in sessions where session.isDirty && !session.isBlank && !session.hasPageChanges {
            guard let interval = session.annotationSavePolicy.autoSaveInterval,
                  let dirtySince = session.dirtySince,
                  now.timeIntervalSince(dirtySince) >= interval else { continue }
            guard let document = loadedPDFDocument(for: session.id) else {
                errors[session.url] = DocumentStoreError.failedToSaveDocument(session.url)
                continue
            }
            let data: Data
            do {
                data = try PDFPageAssembly.data(for: document, rewriteText: session.needsFullTextWrite)
            } catch {
                errors[session.url] = error
                continue
            }
            jobs.append(
                AnnotationAutoSaveJob(
                    sessionID: session.id,
                    url: session.url,
                    annotationGeneration: session.annotationGeneration,
                    data: data
                )
            )
        }
        return (jobs, errors)
    }

    nonisolated static func performAutoSaveJobs(
        _ jobs: [AnnotationAutoSaveJob]
    ) -> [AnnotationAutoSaveResult] {
        jobs.map { job in
            let stagedURL = job.url
                .deletingLastPathComponent()
                .appendingPathComponent(".\(UUID().uuidString).serein-autosave")
            do {
                try job.data.write(to: stagedURL, options: .atomic)
                return AnnotationAutoSaveResult(
                    job: job,
                    stagedURL: stagedURL,
                    errorDescription: nil
                )
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                return AnnotationAutoSaveResult(
                    job: job,
                    stagedURL: nil,
                    errorDescription: error.localizedDescription
                )
            }
        }
    }

    func completeAutoSave(_ results: [AnnotationAutoSaveResult]) -> [URL: Error] {
        var errors: [URL: Error] = [:]
        var savedSessionIDs: Set<UUID> = []
        for result in results {
            if let errorDescription = result.errorDescription {
                if let stagedURL = result.stagedURL {
                    try? FileManager.default.removeItem(at: stagedURL)
                }
                errors[result.job.url] = NSError(
                    domain: "Serein.AnnotationAutoSave",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: errorDescription]
                )
                continue
            }
            guard let stagedURL = result.stagedURL else { continue }
            guard let index = sessions.firstIndex(where: { $0.id == result.job.sessionID }),
                  sessions[index].url == result.job.url,
                  sessions[index].isDirty,
                  sessions[index].annotationGeneration == result.job.annotationGeneration else {
                try? FileManager.default.removeItem(at: stagedURL)
                continue
            }
            do {
                _ = try FileManager.default.replaceItemAt(result.job.url, withItemAt: stagedURL)
                sessions[index].edits.markSaved()
                sessions[index].fileSnapshot = PDFFileSnapshot(url: result.job.url)
                savedSessionIDs.insert(result.job.sessionID)
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                errors[result.job.url] = error
            }
        }
        if savedSessionIDs.isEmpty == false {
            prunePDFDocumentCache()
            notifyChange(.annotations, sessionIDs: savedSessionIDs, annotationPages: [])
        }
        return errors
    }


    func trimUndoStack(for sessionIndex: Int) {
        let overflow = sessions[sessionIndex].undoStack.count - Self.undoStackLimit
        if overflow > 0 {
            sessions[sessionIndex].undoStack.removeFirst(overflow)
        }
    }

    func markAnnotationsDirty(for sessionIndex: Int, now: Date) {
        sessions[sessionIndex].edits.hasAnnotationChanges = true
        sessions[sessionIndex].edits.dirtySince = sessions[sessionIndex].dirtySince ?? now
        sessions[sessionIndex].annotationGeneration &+= 1
    }

    func rebuildAnnotationCache(for sessionIndex: Int) {
        guard let document = try? pdfDocument(for: sessions[sessionIndex].id) else { return }
        sessions[sessionIndex].annotationCache = DocumentHighlightCache(
            groups: HighlightService.buildHighlightGroups(in: document)
        )
        sessions[sessionIndex].isAnnotationCacheLoaded = true
    }

    func upsertCachedAnnotationGroups(from records: [HighlightAnnotationRecord], for sessionIndex: Int) {
        guard sessions[sessionIndex].isAnnotationCacheLoaded else { return }
        sessions[sessionIndex].annotationCache.upsert(HighlightService.buildHighlightGroups(from: records))
    }

    func removeCachedAnnotationGroups(for records: [HighlightAnnotationRecord], from sessionIndex: Int) {
        guard sessions[sessionIndex].isAnnotationCacheLoaded else { return }
        sessions[sessionIndex].annotationCache.removeGroups(withIDs: HighlightService.groupIDs(for: records))
    }

    func ensureAnnotationCacheLoaded(for sessionIndex: Int) {
        guard sessions[sessionIndex].isAnnotationCacheLoaded == false else { return }
        rebuildAnnotationCache(for: sessionIndex)
    }


    func discardUnsavedAnnotations(for sessionID: UUID) throws {
        guard let sourceID = sharedDocumentSessionID(for: sessionID),
              let ownerIndex = sessions.firstIndex(where: { $0.id == sourceID }) else {
            throw DocumentStoreError.missingSession(sessionID)
        }
        let url = sessions[ownerIndex].url
        guard let cleanDocument = PDFDocument(url: url) else {
            throw DocumentStoreError.unreadableDocument(url)
        }
        HighlightService.consolidateComments(in: cleanDocument)
        let affectedIDs = Set(sessions.filter { documentSessionID(for: $0.id) == sourceID }.map(\.id))
        for index in sessions.indices where affectedIDs.contains(sessions[index].id) {
            sessions[index].edits = DocumentEditState()
            sessions[index].needsFullTextWrite = false
            sessions[index].annotationGeneration &+= 1
            sessions[index].undoStack.removeAll()
            sessions[index].redoStack.removeAll()
            sessions[index].annotationCache.clear()
            sessions[index].isAnnotationCacheLoaded = false
            sessions[index].searchCache.clear()
            sessions[index].outlineTree = []
            sessions[index].isOutlineLoaded = false
            sessions[index].fileSnapshot = PDFFileSnapshot(url: url)
            sessions[index].pageCount = cleanDocument.pageCount
            sessions[index].firstPagePosition = cleanDocument.page(at: 0).map {
                ReadingPosition.pageTop(pageIndex: 0, pageBounds: $0.bounds(for: .cropBox))
            }
            clampReadingPositionIfNeeded(for: index, in: cleanDocument)
        }
        pdfDocumentCache[sourceID] = cleanDocument
        touchPDFDocument(sourceID)
        invalidateSearchSnapshots(referencing: affectedIDs)
        notifyChange([.content, .annotations], sessionIDs: affectedIDs)
    }

}
