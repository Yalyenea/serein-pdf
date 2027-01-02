import Foundation
import os

extension DocumentStore {
    func restorePersistedState() throws {
        guard let state = try persistence.loadState() else { return }
        for operation in searchOperations.values { operation.cancel() }
        searchOperations.removeAll()
        sessions = []
        mathPages.invalidate()
        pdfDocumentCache.removeAll()
        pdfDocumentRecency.removeAll()
        searchSnapshots.removeAll()
        searchOptionsByWindowID.removeAll()
        sharedDocumentSources.removeAll()
        var seenIDs = Set<UUID>()
        for reference in state.sessions {
            guard seenIDs.insert(reference.id).inserted else {
                throw DocumentStoreError.invalidPersistedState(L10n.text("Duplicate reading session ID", "阅读会话 ID 重复"))
            }
            guard let reading = reference.readingState else {
                throw DocumentStoreError.invalidPersistedState(L10n.text("Missing saved reading position", "缺少已保存的阅读位置"))
            }
            var session = DocumentSession(
                id: reference.id, url: reference.url, title: reference.title,
                currentPageIndex: reading.readingPosition.pdfPosition?.pageIndex ?? 0,
                displayMode: reading.displayMode,
                scaleMode: reading.scaleMode,
                zoomScale: reading.scaleFactor,
                overviewPageWidth: reading.overviewPageWidth,
                isHorizontalPanLocked: reading.isHorizontalPanLocked ?? false,
                lastReadPosition: reading.readingPosition.pdfPosition,
                epubPosition: reading.readingPosition.epubPosition,
                annotationSavePolicy: appConfiguration.annotations.autoSavePolicy)
            session.needsInitialReadingPosition = reference.needsInitialReadingPosition
            session.tabSessionID = reference.tabSessionID
            sessions.append(session)
        }
        // Each file has one owner, with independent viewports.
        var sourceByURL: [URL: UUID] = [:]
        for reference in state.sessions {
            let url = Self.normalizedDocumentURL(reference.url)
            if let source = reference.documentSourceID {
                guard seenIDs.contains(source), source != reference.id,
                      state.sessions.first(where: { $0.id == source })?.documentSourceID == nil else {
                    throw DocumentStoreError.invalidPersistedState(L10n.text("Invalid shared document source", "共享文档来源无效"))
                }
                sharedDocumentSources[reference.id] = source
                sourceByURL[url] = source
            } else if let source = sourceByURL[url], source != reference.id {
                sharedDocumentSources[reference.id] = source
            } else { sourceByURL[url] = reference.id }
        }
        windowWorkspaces = state.workspaceWindows
        if windowWorkspaces.isEmpty { windowWorkspaces = [WindowWorkspace()] }
        for index in windowWorkspaces.indices {
            if windowWorkspaces[index].tabPresentationMode == .horizontalTitlebar {
                windowWorkspaces[index].isLeftSidebarVisible = false
            }
            for groupIndex in windowWorkspaces[index].groups.indices {
                windowWorkspaces[index].groups[groupIndex].zoomedPane = nil
            }
        }
        outlineAutoHiddenWindowIDs.removeAll()
        selectionAnchorIDsByWindow.removeAll()
        normalizeAllWorkspaces()
        syncPDFFileMonitor()
        notifyChange()
    }


    static let logger = Logger(subsystem: "local.yfff.Serein", category: "DocumentStore")
    static let deferredSnapshotInterval: TimeInterval = 0.15

    /// Forces pending reading-state and document-state writes to disk. Call on app termination.
    func flushPersistence() {
        flushDeferredDocumentStoreSnapshot()
        do {
            try readingStateStore.flush()
        } catch {
            Self.logger.error("Failed to flush reading state: \(error.localizedDescription, privacy: .public)")
        }
        do {
            try persistence.flush()
        } catch {
            Self.logger.error("Failed to flush document state: \(error.localizedDescription, privacy: .public)")
        }
    }

    func persistDocumentStoreState() {
        guard persistence.prefersDeferredSnapshotCapture else {
            writeDocumentStoreSnapshotNow()
            return
        }
        hasPendingPersistedState = true
        pendingSnapshotWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flushDeferredDocumentStoreSnapshot()
            }
        }
        pendingSnapshotWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.deferredSnapshotInterval, execute: workItem)
    }

    func flushDeferredDocumentStoreSnapshot() {
        pendingSnapshotWorkItem?.cancel()
        pendingSnapshotWorkItem = nil
        guard hasPendingPersistedState else { return }
        hasPendingPersistedState = false
        writeDocumentStoreSnapshotNow()
    }

    private func writeDocumentStoreSnapshotNow() {
        let state = makePersistedDocumentStoreState()
        do {
            try persistence.saveState(state)
        } catch {
            Self.logger.error("Failed to persist document store: \(error.localizedDescription, privacy: .public)")
        }
    }

    func makePersistedDocumentStoreState() -> PersistedDocumentStoreState {
        let persistedSessions = sessions.filter { !$0.isBlank }
        let blankIDs = Set(sessions.filter(\.isBlank).map(\.id))
        var windows = windowWorkspaces
        for windowIndex in windows.indices {
            windows[windowIndex].isRightSidebarVisible = preferredOutlineVisibility(in: windows[windowIndex])
            windows[windowIndex].sessionIDs.removeAll { blankIDs.contains($0) }
            windows[windowIndex].selectedSessionIDs.subtract(blankIDs)
            removeLayoutSessions(blankIDs, from: &windows[windowIndex])
            if windows[windowIndex].activeGroup == nil {
                if let last = windows[windowIndex].groups.last {
                    windows[windowIndex].activeGroupID = last.id
                } else if let firstID = windows[windowIndex].sessionIDs.first {
                    windows[windowIndex].activeGroup = ReaderLayoutGroup(sessionID: firstID)
                }
            }
            for groupIndex in windows[windowIndex].groups.indices {
                windows[windowIndex].groups[groupIndex].zoomedPane = nil
            }
        }
        let references = persistedSessions.map { session in
            PersistedDocumentStoreState.SessionReference(
                id: session.id, url: session.url, title: session.title,
                documentSourceID: sharedDocumentSources[session.id], tabSessionID: session.tabSessionID,
                readingState: makePersistedReadingState(for: session),
                needsInitialReadingPosition: session.needsInitialReadingPosition)
        }
        return PersistedDocumentStoreState(sessions: references, workspaceWindows: windows)
    }

    func makePersistedReadingState(for session: DocumentSession) -> PersistedReadingState {
        PersistedReadingState(
            url: session.url,
            displayMode: session.displayMode,
            scaleMode: session.scaleMode,
            scaleFactor: session.zoomScale,
            readingPosition: session.readingLocation,
            isHorizontalPanLocked: session.isHorizontalPanLocked,
            overviewPageWidth: session.overviewPageWidth
        )
    }

    func persistReadingState(for session: DocumentSession) {
        guard session.isBlank == false else { return }
        persistDocumentStoreState()
        guard session.tabSessionID == nil else { return }
        do {
            try readingStateStore.saveState(makePersistedReadingState(for: session))
        } catch {
            Self.logger.error("Failed to persist reading state for \(session.url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

}

#if DEBUG
extension DocumentStore {
    func setSplitLayout(_ layout: ReaderSplitLayout, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].splitLayout != layout else { return }
        windowWorkspaces[index].splitLayout = layout
        notifyChange(.tabs, windowIDs: [windowID])
    }

    func setAnnotationSavePolicy(_ policy: AnnotationSavePolicy, for sessionID: UUID) {
        let sessionID = documentSessionID(for: sessionID)
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[sessionIndex].annotationSavePolicy != policy else { return }
        sessions[sessionIndex].annotationSavePolicy = policy
        notifyChange(.annotations, sessionIDs: [sessionID], annotationPages: [])
    }

    @discardableResult
    func autoSaveDirtySessions(now: Date = Date()) -> [URL: Error] {
        let prepared = prepareAutoSaveJobs(now: now)
        let results = Self.performAutoSaveJobs(prepared.jobs)
        var errors = prepared.errors
        errors.merge(completeAutoSave(results)) { _, latest in latest }
        return errors
    }

    func testingIsSearchInFlight(in windowID: UUID) -> Bool {
        searchOperations[windowID] != nil
    }
}
#endif

enum DocumentStoreError: Error, LocalizedError {
    case missingSession(UUID)
    case blankSession(UUID)
    case unreadableDocument(URL)
    case failedToSaveDocument(URL)
    case invalidPersistedState(String)

    var errorDescription: String? {
        switch self {
        case let .invalidPersistedState(reason):
            L10n.text("Invalid saved workspace: \(reason)", "已保存的工作区无效：\(reason)")
        case let .missingSession(id):
            L10n.text("Missing PDF session \(id.uuidString)", "缺少 PDF 会话：\(id.uuidString)")
        case let .blankSession(id):
            L10n.text("Blank tab \(id.uuidString) has no PDF", "空白标签页 \(id.uuidString) 没有 PDF")
        case let .unreadableDocument(url):
            L10n.text("Unable to open \(url.path)", "无法打开文件：\(url.path)")
        case let .failedToSaveDocument(url):
            L10n.text("Unable to save PDF at \(url.path)", "无法保存 PDF：\(url.path)")
        }
    }
}
