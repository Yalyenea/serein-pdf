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

        sessions[sessionIndex].isDirty = isDirty
        sessions[sessionIndex].dirtySince = isDirty ? (sessions[sessionIndex].dirtySince ?? now) : nil
        if isDirty == false {
            prunePDFDocumentCache()
        }
        notifyChange(.annotations, sessionIDs: [sessionID])
    }

    func noteHighlightsAdded(_ records: [HighlightAnnotationRecord], for sessionID: UUID, now: Date = Date()) {
        let sessionID = documentSessionID(for: sessionID)
        guard records.isEmpty == false,
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[sessionIndex].undoStack.append(.added(records))
        sessions[sessionIndex].redoStack.removeAll()
        trimUndoStack(for: sessionIndex)
        markAnnotationsDirty(for: sessionIndex, now: now)
        upsertCachedAnnotationGroups(from: records, for: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID])
    }

    func noteHighlightsRemoved(_ records: [HighlightAnnotationRecord], for sessionID: UUID, now: Date = Date()) {
        let sessionID = documentSessionID(for: sessionID)
        guard records.isEmpty == false,
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[sessionIndex].undoStack.append(.removed(records))
        sessions[sessionIndex].redoStack.removeAll()
        trimUndoStack(for: sessionIndex)
        markAnnotationsDirty(for: sessionIndex, now: now)
        removeCachedAnnotationGroups(for: records, from: sessionIndex)
        notifyChange(.annotations, sessionIDs: [sessionID])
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
        notifyChange(.annotations, sessionIDs: [sessionID])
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
        notifyChange(.annotations, sessionIDs: [sessionID])
        return true
    }

    func recordHighlightUndo(_ operation: HighlightUndoOperation, for sessionID: UUID) {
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
        let sessionID = documentSessionID(for: sessionID)
        guard let document = try? pdfDocument(for: sessionID),
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
              let operation = sessions[sessionIndex].undoStack.popLast() else { return false }

        switch operation {
        case let .added(records):
            HighlightService.removeHighlights(records, in: document)
        case let .removed(records):
            HighlightService.reinsertHighlights(records, in: document)
        }

        sessions[sessionIndex].redoStack.append(operation)
        markAnnotationsDirty(for: sessionIndex, now: Date())
        switch operation {
        case let .added(records):
            removeCachedAnnotationGroups(for: records, from: sessionIndex)
        case let .removed(records):
            upsertCachedAnnotationGroups(from: records, for: sessionIndex)
        }
        notifyChange(.annotations, sessionIDs: [sessionID])
        return true
    }

    @discardableResult
    func redoLastHighlight(for sessionID: UUID) -> Bool {
        let sessionID = documentSessionID(for: sessionID)
        guard let document = try? pdfDocument(for: sessionID),
              let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
              let operation = sessions[sessionIndex].redoStack.popLast() else { return false }

        switch operation {
        case let .added(records):
            HighlightService.reinsertHighlights(records, in: document)
        case let .removed(records):
            HighlightService.removeHighlights(records, in: document)
        }

        sessions[sessionIndex].undoStack.append(operation)
        markAnnotationsDirty(for: sessionIndex, now: Date())
        switch operation {
        case let .added(records):
            upsertCachedAnnotationGroups(from: records, for: sessionIndex)
        case let .removed(records):
            removeCachedAnnotationGroups(for: records, from: sessionIndex)
        }
        notifyChange(.annotations, sessionIDs: [sessionID])
        return true
    }


    func saveAnnotations(for sessionID: UUID) throws {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[sessionIndex].isBlank == false else { return }
        guard sessions[sessionIndex].isDirty else { return }
        let document = try pdfDocument(for: sessionID)
        guard document.write(to: sessions[sessionIndex].url) else {
            throw DocumentStoreError.failedToSaveDocument(sessions[sessionIndex].url)
        }

        sessions[sessionIndex].annotationGeneration &+= 1
        sessions[sessionIndex].isDirty = false
        sessions[sessionIndex].dirtySince = nil
        sessions[sessionIndex].fileSnapshot = PDFFileSnapshot(url: sessions[sessionIndex].url)
        prunePDFDocumentCache()
        notifyChange(.annotations, sessionIDs: [sessionID])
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
        for session in sessions where session.isDirty && session.isBlank == false {
            guard let interval = session.annotationSavePolicy.autoSaveInterval,
                  let dirtySince = session.dirtySince,
                  now.timeIntervalSince(dirtySince) >= interval else { continue }
            guard let document = loadedPDFDocument(for: session.id),
                  let data = document.dataRepresentation() else {
                errors[session.url] = DocumentStoreError.failedToSaveDocument(session.url)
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
                sessions[index].isDirty = false
                sessions[index].dirtySince = nil
                sessions[index].fileSnapshot = PDFFileSnapshot(url: result.job.url)
                savedSessionIDs.insert(result.job.sessionID)
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                errors[result.job.url] = error
            }
        }
        if savedSessionIDs.isEmpty == false {
            prunePDFDocumentCache()
            notifyChange(.annotations, sessionIDs: savedSessionIDs)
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
        sessions[sessionIndex].isDirty = true
        sessions[sessionIndex].dirtySince = sessions[sessionIndex].dirtySince ?? now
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
            sessions[index].isDirty = false
            sessions[index].dirtySince = nil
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
        }
        pdfDocumentCache[sourceID] = cleanDocument
        touchPDFDocument(sourceID)
        invalidateSearchSnapshots(referencing: affectedIDs)
        notifyChange([.content, .annotations], sessionIDs: affectedIDs)
    }

}
