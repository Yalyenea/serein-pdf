import Foundation

extension DocumentStore {
    func makeEmptyWindowWorkspace(
        copyingFrom source: WindowWorkspace,
        isRightSidebarVisible: Bool,
        rightSidebarMode: RightSidebarMode
    ) -> WindowWorkspace {
        var workspace = WindowWorkspace(
            tabPresentationMode: source.tabPresentationMode,
            isLeftSidebarVisible: source.isLeftSidebarVisible,
            isRightSidebarVisible: isRightSidebarVisible,
            rightSidebarMode: rightSidebarMode,
            leftSidebarWidth: source.leftSidebarWidth,
            rightSidebarWidth: source.rightSidebarWidth,
            windowFrame: source.windowFrame?.cascaded()
        )
        workspace.navigatorPosition = source.navigatorPosition
        workspace.stacksSidebars = source.stacksSidebars
        workspace.stackedTabsFraction = source.stackedTabsFraction
        return workspace
    }

    func createWindow(copyingFrom sourceWindowID: UUID? = nil) -> UUID {
        let source = sourceWindowID.flatMap(windowWorkspace(for:)) ?? windowWorkspaces.first ?? WindowWorkspace()
        var copy = makeEmptyWindowWorkspace(
            copyingFrom: source,
            isRightSidebarVisible: preferredOutlineVisibility(in: source),
            rightSidebarMode: .outline
        )
        normalizeWorkspace(&copy)
        windowWorkspaces.append(copy)
        notifyChange(.content, windowIDs: [copy.id])
        return copy.id
    }

    func closeWindow(id windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        let comparisonTabs = Set(sessions.lazy.filter(\.isEPUB).compactMap(\.tabSessionID))
        for tabID in comparisonTabs where windowWorkspaces[index].sessionIDs.contains(tabID) {
            preserveClosingComparison(for: tabID)
        }
        windowWorkspaces.remove(at: index)
        selectionAnchorIDsByWindow.removeValue(forKey: windowID)
        outlineAutoHiddenWindowIDs.remove(windowID)
        removeUnreferencedSessions()
        cancelSearchOperation(in: windowID)
        searchSnapshots.removeValue(forKey: windowID)
        searchOptionsByWindowID.removeValue(forKey: windowID)
        prunePDFDocumentCache()
        notifyChange(.content)
    }

    func mergeAllWindows(into targetWindowID: UUID) {
        guard let targetIndex = windowWorkspaces.firstIndex(where: { $0.id == targetWindowID }) else { return }
        let sources = windowWorkspaces.filter { $0.id != targetWindowID }
        guard !sources.isEmpty else { return }
        var target = windowWorkspaces[targetIndex]
        for source in sources {
            target.sessionIDs.append(contentsOf: source.sessionIDs.filter { !target.sessionIDs.contains($0) })
            target.groups.append(contentsOf: source.groups)
            if target.activeGroupID == nil { target.activeGroupID = source.activeGroupID }
            target.recentlyClosedURLs.append(contentsOf: source.recentlyClosedURLs)
            target.documentMRU.append(contentsOf: source.documentMRU)
            selectionAnchorIDsByWindow.removeValue(forKey: source.id)
            outlineAutoHiddenWindowIDs.remove(source.id)
            cancelSearchOperation(in: source.id)
            searchSnapshots.removeValue(forKey: source.id)
            searchOptionsByWindowID.removeValue(forKey: source.id)
        }
        target.continuousReadingState = ContinuousReadingState()
        target.selectedSessionIDs = []
        target.recentlyClosedURLs = Array(target.recentlyClosedURLs.suffix(Self.recentlyClosedLimit))
        normalizeWorkspace(&target)
        windowWorkspaces[targetIndex] = target
        let sourceIDs = Set(sources.map(\.id))
        windowWorkspaces.removeAll { sourceIDs.contains($0.id) }
        rebuildSearchIfNeeded(in: targetWindowID)
        notifyChange(.content)
    }

    func moveActiveSessionToNewWindow(from sourceWindowID: UUID) -> UUID? {
        guard let sourceIndex = windowWorkspaces.firstIndex(where: { $0.id == sourceWindowID }),
              let sessionID = publicSessionID(
                for: windowWorkspaces[sourceIndex].activeSessionID,
                in: windowWorkspaces[sourceIndex]
              ) else { return nil }

        let source = windowWorkspaces[sourceIndex]
        guard source.sessionIDs.contains(sessionID) else { return nil }

        let destination = makeEmptyWindowWorkspace(
            copyingFrom: source,
            isRightSidebarVisible: source.isRightSidebarVisible,
            rightSidebarMode: source.rightSidebarMode
        )

        windowWorkspaces.append(destination)
        let destinationIndex = windowWorkspaces.index(before: windowWorkspaces.endIndex)
        guard transferSession(
            sessionID,
            fromWorkspaceAt: sourceIndex,
            toWorkspaceAt: destinationIndex,
            readingSessionID: source.activeSessionID
        ) else {
            windowWorkspaces.remove(at: destinationIndex)
            return nil
        }

        notifyChange(.content, windowIDs: [sourceWindowID, destination.id])
        return destination.id
    }

    @discardableResult
    func moveSession(_ sessionID: UUID, from sourceWindowID: UUID, to destinationWindowID: UUID) -> Bool {
        guard sourceWindowID != destinationWindowID,
              let sourceIndex = windowWorkspaces.firstIndex(where: { $0.id == sourceWindowID }),
              let destinationIndex = windowWorkspaces.firstIndex(where: { $0.id == destinationWindowID }),
              let resolvedSessionID = publicSessionID(
                for: sessionID,
                in: windowWorkspaces[sourceIndex]
              ),
              transferSession(
                resolvedSessionID,
                fromWorkspaceAt: sourceIndex,
                toWorkspaceAt: destinationIndex,
                readingSessionID: sessionID == resolvedSessionID ? nil : sessionID
              ) else { return false }

        notifyChange(.content, windowIDs: [sourceWindowID, destinationWindowID])
        return true
    }


    @discardableResult
    func open(documentAt url: URL) throws -> DocumentSession {
        try open(documentAt: url, in: defaultWindowID)
    }

    @discardableResult
    func open(documentAt url: URL, in windowID: UUID, targetPane: ReaderPane? = nil) throws -> DocumentSession {
        let openedSessions = try open(documentsAt: [url], in: windowID, targetPane: targetPane)
        guard let session = openedSessions.first else {
            throw DocumentStoreError.unreadableDocument(url)
        }
        return session
    }

    @discardableResult
    func open(documentsAt urls: [URL], in windowID: UUID, targetPane: ReaderPane? = nil) throws -> [DocumentSession] {
        // Validate the batch before adding tabs to the window.
        for url in urls where !FileManager.default.isReadableFile(atPath: url.path) {
            throw DocumentStoreError.unreadableDocument(url)
        }
        let openedSessions = try urls.map { try ensurePublicSession(documentAt: $0, seed: nil, in: windowID) }
        guard !openedSessions.isEmpty else { return [] }
        recentDocumentURLs = (try? recentFilesStore.recordOpen(for: openedSessions.map(\.url))) ?? recentDocumentURLs
        selectSessions(openedSessions.map(\.id), in: windowID, notify: false)
        if let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }) {
            windowWorkspaces[workspaceIndex].continuousReadingState = ContinuousReadingState()
        }
        if let last = openedSessions.last {
            activateSession(sessionID: last.id, in: windowID, targetPane: targetPane, notify: false)
        }
        syncPDFFileMonitor()
        notifyChange([.content, .tabs, .recentFiles], windowIDs: [windowID])
        return openedSessions
    }

    @discardableResult
    func newBlankTab(in windowID: UUID? = nil, targetPane: ReaderPane? = nil) -> DocumentSession {
        let targetWindowID = windowID ?? defaultWindowID
        let session = DocumentSession.blank(
            displayMode: appConfiguration.reader.defaultDisplayMode,
            scaleMode: defaultScaleMode,
            annotationSavePolicy: appConfiguration.annotations.autoSavePolicy
        )

        sessions.append(session)
        attach(sessionID: session.id, to: targetWindowID)
        selectSessions([session.id], in: targetWindowID, notify: false)
        if let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == targetWindowID }) {
            windowWorkspaces[workspaceIndex].continuousReadingState = ContinuousReadingState()
        }
        activateSession(sessionID: session.id, in: targetWindowID, targetPane: targetPane, notify: false)
        notifyChange([.content, .tabs], windowIDs: [targetWindowID])
        return session
    }

    func refreshRecentDocumentURLsFromStore() {
        let refreshedRecentURLs = (try? recentFilesStore.loadRecentFiles()) ?? recentDocumentURLs
        guard refreshedRecentURLs != recentDocumentURLs else { return }
        recentDocumentURLs = refreshedRecentURLs
        notifyChange(.recentFiles, persistState: false)
    }

    func close(sessionID: UUID) {
        close(sessionID: sessionID, from: defaultWindowID)
    }

    func close(sessionID: UUID, from windowID: UUID) {
        guard let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              let publicID = publicSessionID(for: sessionID, in: windowWorkspaces[workspaceIndex]),
              let closedSession = session(for: publicID) else { return }
        let sessionID = publicID

        let sessionIndexInWindow = windowWorkspaces[workspaceIndex].sessionIDs.firstIndex(of: sessionID)
        let closesVisibleSplitSession = isSessionReferencedInSplit(sessionID, workspace: windowWorkspaces[workspaceIndex])
        guard sessionIndexInWindow != nil || closesVisibleSplitSession else { return }

        if closedSession.isEPUB { preserveClosingComparison(for: sessionID) }
        if let sessionIndexInWindow {
            windowWorkspaces[workspaceIndex].sessionIDs.remove(at: sessionIndexInWindow)
        }
        if closedSession.isBlank == false {
            pushRecentlyClosed(closedSession.url, in: windowID)
        }
        let remainingWindowSessionIDs = windowWorkspaces[workspaceIndex].sessionIDs
        let preferredSessionID = sessionIndexInWindow == nil || remainingWindowSessionIDs.isEmpty
            ? nil
            : remainingWindowSessionIDs[min(max((sessionIndexInWindow ?? 0) - 1, 0), remainingWindowSessionIDs.count - 1)]
        clearSplitReferences(to: sessionID, in: &windowWorkspaces[workspaceIndex])
        normalizeWorkspace(&windowWorkspaces[workspaceIndex], preferredSessionID: preferredSessionID)
        removeUnreferencedSessions()
        rebuildSearchIfNeeded(in: windowID)
        notifyChange([.content, .tabs], windowIDs: [windowID])
    }

    func popRecentlyClosed() -> URL? {
        popRecentlyClosed(in: defaultWindowID)
    }

    func popRecentlyClosed(in windowID: UUID) -> URL? {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].recentlyClosedURLs.isEmpty == false else { return nil }
        let url = windowWorkspaces[index].recentlyClosedURLs.removeLast()
        notifyChange(.content, windowIDs: [windowID])
        return url
    }

    func closeActiveSession() {
        closeActiveSession(in: defaultWindowID)
    }

    func closeActiveSession(in windowID: UUID) {
        guard let activeSessionID = activeSessionID(in: windowID) else { return }
        close(sessionID: activeSessionID, from: windowID)
    }

    func activate(sessionID: UUID) {
        activate(sessionID: sessionID, in: defaultWindowID)
    }

    func activate(sessionID: UUID, in windowID: UUID, targetPane: ReaderPane? = nil) {
        activateSession(sessionID: sessionID, in: windowID, targetPane: targetPane, notify: true)
    }

    /// Activates a user-facing tab as one store mutation so selection, search
    /// teardown and reader activation publish a single coherent snapshot.
    func activateTab(sessionID: UUID, in windowID: UUID, targetPane: ReaderPane? = nil) {
        guard session(for: sessionID) != nil,
              let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[workspaceIndex].sessionIDs.contains(sessionID) else { return }

        let previousSearchTargetIDs = Set(
            searchSnapshots[windowID]?.source.targets.map(\.sessionID) ?? []
        )
        cancelSearchOperation(in: windowID)
        searchSnapshots.removeValue(forKey: windowID)

        var workspace = windowWorkspaces[workspaceIndex]
        workspace.selectedSessionIDs = [sessionID]
        selectionAnchorIDsByWindow[workspace.id] = sessionID
        workspace.searchQuery = ""
        workspace.endSearchNavigation()
        if let targetPane {
            _ = activateSessionForSplitEdit(
                sessionID: sessionID,
                targetPane: targetPane,
                in: &workspace
            )
        } else if workspace.isSplitEnabled, session(for: sessionID)?.isBlank == false,
                  var group = workspace.activeGroup {
            let matching = group.root.paneIDs.filter {
                publicSessionID(for: group.sessionIDsByPane[$0], in: workspace) == sessionID
            }
            if !matching.contains(group.focusedPane), let visible = matching.first {
                group.focusedPane = visible
                if group.zoomedPane != nil { group.zoomedPane = visible }
            } else if matching.isEmpty {
                let pane = group.focusedPane
                // Preserve the last independent viewport when its tab loses its only visible reader.
                if let previous = group.sessionIDsByPane[pane].flatMap(session(for:)),
                   previous.isPDF,
                   let tabID = previous.tabSessionID,
                   !group.sessionIDsByPane.contains(where: {
                       $0.key != pane && publicSessionID(for: $0.value, in: workspace) == tabID
                   }) {
                    copyReadingState(from: previous, to: tabID)
                }
                group.sessionIDsByPane[pane] = sessionID
            }
            workspace.activeGroup = group
        } else {
            activateSessionForTabNavigation(sessionID: sessionID, in: &workspace)
        }
        normalizeWorkspace(&workspace)
        windowWorkspaces[workspaceIndex] = workspace
        removeUnreferencedSessions()
        recordActiveDocument(in: windowID)
        clearUnusedSearchCaches(for: previousSearchTargetIDs)
        prunePDFDocumentCache()
        notifyChange([.tabs, .search, .rightSidebarMode], windowIDs: [windowID])
    }

    func activateSession(sessionID: UUID, in windowID: UUID, targetPane: ReaderPane?, notify: Bool) {
        guard session(for: sessionID) != nil,
              let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }

        var workspace = windowWorkspaces[workspaceIndex]
        guard workspace.sessionIDs.contains(sessionID) else { return }
        if let targetPane {
            _ = activateSessionForSplitEdit(
                sessionID: sessionID,
                targetPane: targetPane,
                in: &workspace
            )
        } else {
            activateSessionForTabNavigation(sessionID: sessionID, in: &workspace)
        }

        normalizeWorkspace(&workspace)
        windowWorkspaces[workspaceIndex] = workspace
        removeUnreferencedSessions()
        recordActiveDocument(in: windowID)
        rebuildSearchIfNeeded(in: windowID)
        if notify {
            notifyChange(.tabs, windowIDs: [windowID])
        }
    }

    func activatePreviousSession() {
        activatePreviousSession(in: defaultWindowID)
    }

    func activatePreviousSession(in windowID: UUID) {
        guard let workspace = windowWorkspace(for: windowID),
              let activeSessionID = workspace.activeSessionID,
              let tabSessionID = publicSessionID(for: activeSessionID, in: workspace),
              let currentIndex = workspace.sessionIDs.firstIndex(of: tabSessionID),
              workspace.sessionIDs.count > 1 else { return }
        let previousIndex = (currentIndex - 1 + workspace.sessionIDs.count) % workspace.sessionIDs.count
        activateTab(sessionID: workspace.sessionIDs[previousIndex], in: windowID)
    }

    func activateNextSession() {
        activateNextSession(in: defaultWindowID)
    }

    func activateNextSession(in windowID: UUID) {
        guard let workspace = windowWorkspace(for: windowID),
              let activeSessionID = workspace.activeSessionID,
              let tabSessionID = publicSessionID(for: activeSessionID, in: workspace),
              let currentIndex = workspace.sessionIDs.firstIndex(of: tabSessionID),
              workspace.sessionIDs.count > 1 else { return }
        let nextIndex = (currentIndex + 1) % workspace.sessionIDs.count
        activateTab(sessionID: workspace.sessionIDs[nextIndex], in: windowID)
    }

    func selectedSessionIDs(in windowID: UUID) -> Set<UUID> {
        windowWorkspace(for: windowID)?.selectedSessionIDs ?? []
    }

    func selectedSessionIDsInWindowOrder(in windowID: UUID) -> [UUID] {
        guard let workspace = windowWorkspace(for: windowID) else { return [] }
        return workspace.sessionIDs.filter { workspace.selectedSessionIDs.contains($0) }
    }

    func selectSessions(_ sessionIDs: [UUID], in windowID: UUID) {
        selectSessions(sessionIDs, in: windowID, notify: true)
    }

    func selectSessions(_ sessionIDs: [UUID], in windowID: UUID, notify: Bool) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        let validIDs = Set(windowWorkspaces[index].sessionIDs)
        let selected = Set(sessionIDs.filter { validIDs.contains($0) })
        selectionAnchorIDsByWindow[windowWorkspaces[index].id] =
            sessionIDs.first { validIDs.contains($0) }
        guard windowWorkspaces[index].selectedSessionIDs != selected else { return }
        windowWorkspaces[index].selectedSessionIDs = selected
        if notify {
            notifyChange(.tabs, windowIDs: [windowID], persistState: false)
        }
    }

    func toggleSessionSelection(_ sessionID: UUID, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].sessionIDs.contains(sessionID) else { return }
        var selected = windowWorkspaces[index].selectedSessionIDs
        if selected.contains(sessionID) {
            selected.remove(sessionID)
        } else {
            selected.insert(sessionID)
        }
        windowWorkspaces[index].selectedSessionIDs = selected
        selectionAnchorIDsByWindow[windowWorkspaces[index].id] =
            selected.contains(sessionID) ? sessionID : windowWorkspaces[index].sessionIDs.first { selected.contains($0) }
        notifyChange(.tabs, windowIDs: [windowID], persistState: false)
    }

    func selectSessionRange(through sessionID: UUID, in windowID: UUID, extending: Bool = false) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              let targetIndex = windowWorkspaces[index].sessionIDs.firstIndex(of: sessionID) else { return }
        let workspace = windowWorkspaces[index]
        let activeTabID = publicSessionID(for: workspace.activeSessionID, in: workspace)
        let anchorID = selectionAnchorIDsByWindow[workspace.id]
            ?? activeTabID.flatMap { workspace.selectedSessionIDs.contains($0) ? $0 : nil }
            ?? workspace.sessionIDs.first { workspace.selectedSessionIDs.contains($0) }
            ?? activeTabID
            ?? workspace.sessionIDs.first
        guard let anchorID,
              let anchorIndex = workspace.sessionIDs.firstIndex(of: anchorID) else { return }
        let bounds = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
        selectionAnchorIDsByWindow[workspace.id] = anchorID
        let range = Set(workspace.sessionIDs[bounds])
        windowWorkspaces[index].selectedSessionIDs = extending ? workspace.selectedSessionIDs.union(range) : range
        notifyChange(.tabs, windowIDs: [windowID], persistState: false)
    }

    func isContinuousReadingEnabled(in windowID: UUID) -> Bool {
        windowWorkspace(for: windowID)?.continuousReadingState.isEnabled == true
    }

    func continuousReadingSessionIDs(in windowID: UUID) -> [UUID] {
        windowWorkspace(for: windowID)?.continuousReadingState.orderedSessionIDs ?? []
    }

    func canStartContinuousReadingFromSelection(in windowID: UUID) -> Bool {
        selectedPDFSessionIDs(in: windowID).count > 1
    }

    func selectedPDFSessionIDs(in windowID: UUID) -> [UUID] {
        selectedSessionIDsInWindowOrder(in: windowID).filter { session(for: $0)?.isPDF == true }
    }

    @discardableResult
    func startContinuousReadingFromSelectedSessions(in windowID: UUID) -> Bool {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return false }
        let workspace = windowWorkspaces[index]
        let orderedSelection = selectedPDFSessionIDs(in: windowID)
        guard orderedSelection.count > 1 else { return false }
        windowWorkspaces[index].continuousReadingState = ContinuousReadingState(orderedSessionIDs: orderedSelection)
        windowWorkspaces[index].selectedSessionIDs = Set(orderedSelection)
        let activeTabID = publicSessionID(for: workspace.activeSessionID, in: workspace)
        if selectionAnchorIDsByWindow[workspace.id].map({ orderedSelection.contains($0) }) != true {
            selectionAnchorIDsByWindow[workspace.id] =
                activeTabID.flatMap { orderedSelection.contains($0) ? $0 : nil } ?? orderedSelection.first
        }
        if activeTabID.map({ orderedSelection.contains($0) }) != true,
           let firstSessionID = orderedSelection.first {
            activateSession(sessionID: firstSessionID, in: windowID, targetPane: nil, notify: false)
        }
        notifyChange([.content, .tabs], windowIDs: [windowID])
        return true
    }

    func stopContinuousReading(in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].continuousReadingState.isEnabled else { return }
        windowWorkspaces[index].continuousReadingState = ContinuousReadingState()
        notifyChange([.content, .tabs], windowIDs: [windowID])
    }

    @discardableResult
    func toggleContinuousReadingFromSelection(in windowID: UUID) -> Bool {
        if isContinuousReadingEnabled(in: windowID) {
            stopContinuousReading(in: windowID)
            return false
        }
        return startContinuousReadingFromSelectedSessions(in: windowID)
    }

    func continuousReadingTarget(from sessionID: UUID, direction: Int, in windowID: UUID) -> ContinuousReadingTarget? {
        guard direction != 0,
              let workspace = windowWorkspace(for: windowID),
              workspace.continuousReadingState.isEnabled,
              let currentIndex = workspace.continuousReadingState.orderedSessionIDs.firstIndex(of: sessionID) else {
            return nil
        }
        let targetIndex = direction > 0 ? currentIndex + 1 : currentIndex - 1
        guard workspace.continuousReadingState.orderedSessionIDs.indices.contains(targetIndex) else { return nil }
        let targetSessionID = workspace.continuousReadingState.orderedSessionIDs[targetIndex]
        guard let document = try? pdfDocument(for: targetSessionID), document.pageCount > 0 else { return nil }
        let pageIndex = direction > 0 ? 0 : document.pageCount - 1
        guard let page = document.page(at: pageIndex) else { return nil }
        let pageBounds = page.bounds(for: .cropBox)
        let readingPosition = direction > 0
            ? ReadingPosition.pageTop(pageIndex: pageIndex, pageBounds: pageBounds)
            : ReadingPosition.pageBottom(pageIndex: pageIndex, pageBounds: pageBounds)
        return ContinuousReadingTarget(sessionID: targetSessionID, readingPosition: readingPosition)
    }

    @discardableResult
    func activateContinuousReadingTarget(
        _ target: ContinuousReadingTarget,
        in windowID: UUID,
        targetPane: ReaderPane?
    ) -> UUID? {
        guard let workspaceIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else {
            return nil
        }
        var workspace = windowWorkspaces[workspaceIndex]
        guard workspace.sessionIDs.contains(target.sessionID) else { return nil }

        if let targetPane {
            _ = activateSessionForSplitEdit(
                sessionID: target.sessionID,
                targetPane: targetPane,
                in: &workspace
            )
        } else {
            activateSessionForTabNavigation(sessionID: target.sessionID, in: &workspace)
        }
        normalizeWorkspace(&workspace)

        let resolvedSessionID = targetPane.flatMap { workspace.activeGroup?.sessionIDsByPane[$0] }
            ?? workspace.activeSessionID
        guard let resolvedSessionID,
              let sessionIndex = sessions.firstIndex(where: { $0.id == resolvedSessionID }) else {
            return nil
        }

        sessions[sessionIndex].currentPageIndex = target.readingPosition.pageIndex
        sessions[sessionIndex].lastReadPosition = target.readingPosition
        sessions[sessionIndex].needsInitialReadingPosition = false
        persistReadingState(for: sessions[sessionIndex])
        windowWorkspaces[workspaceIndex] = workspace
        removeUnreferencedSessions()
        rebuildSearchIfNeeded(in: windowID)
        notifyChange([.tabs, .readingPosition], windowIDs: [windowID], sessionIDs: [resolvedSessionID])
        return resolvedSessionID
    }

    func setFocusedPane(_ pane: ReaderPane, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].paneIDs.contains(pane),
              windowWorkspaces[index].focusedPane != pane else { return }
        windowWorkspaces[index].focusedPane = pane
        syncSplitTabSelection(in: windowID)
        recordActiveDocument(in: windowID)
        rebuildSearchIfNeeded(in: windowID)
        notifyChange(.tabs, windowIDs: [windowID])
    }

    func setSplitEnabled(_ isEnabled: Bool, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].isSplitEnabled != isEnabled,
              windowWorkspaces[index].activeSessionID != nil else { return }
        var change: DocumentStoreChange = .content
        if isEnabled {
            windowWorkspaces[index].isSplitEnabled = true
        } else {
            guard let focusedID = windowWorkspaces[index].activeSessionID,
                  let publicID = publicSessionID(for: focusedID, in: windowWorkspaces[index]),
                  var group = windowWorkspaces[index].activeGroup else { return }
            group.root = .pane(.primary)
            group.sessionIDsByPane = [.primary: publicID]
            group.focusedPane = .primary
            group.zoomedPane = nil
            windowWorkspaces[index].activeGroup = group
            if focusedID != publicID, let focused = session(for: focusedID) {
                adoptComparison(focused, for: publicID)
                change.insert(.readingPosition)
            }
        }
        removeUnreferencedSessions()
        rebuildSearchIfNeeded(in: windowID)
        notifyChange(change, windowIDs: [windowID])
    }

    func setTabPresentationMode(_ mode: TabPresentationMode) {
        setTabPresentationMode(mode, in: defaultWindowID)
    }

    func setTabPresentationMode(_ mode: TabPresentationMode, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        if windowWorkspaces[index].tabPresentationMode == mode {
            if mode == .verticalSidebar { setLeftSidebarVisible(true, in: windowID) }
            return
        }
        windowWorkspaces[index].tabPresentationMode = mode
        windowWorkspaces[index].isLeftSidebarVisible = mode == .verticalSidebar
        notifyChange([.tabs, .sidebarVisibility], windowIDs: [windowID])
    }


    func activateSessionForTabNavigation(sessionID: UUID, in workspace: inout WindowWorkspace) {
        let sourceID = documentSessionID(for: sessionID)
        let hasSeparatePublicCopies = workspace.sessionIDs.filter {
            documentSessionID(for: $0) == sourceID
        }.count > 1
        let matches: (UUID) -> Bool = { id in
            if hasSeparatePublicCopies {
                return id == sessionID || self.session(for: id)?.tabSessionID == sessionID
            }
            return self.documentSessionID(for: id) == sourceID
        }
        let containsDocument: (ReaderLayoutGroup) -> Bool = { $0.sessionIDs.contains(where: matches) }
        let current = workspace.activeGroup.flatMap { containsDocument($0) ? $0 : nil }
        if var group = current ?? workspace.groups.last(where: containsDocument) {
            let focusedMatches = group.sessionIDsByPane[group.focusedPane].map(matches) == true
            if !focusedMatches, let pane = group.root.paneIDs.first(where: {
                group.sessionIDsByPane[$0].map(matches) == true
            }) { group.focusedPane = pane }
            workspace.activeGroup = group
        } else {
            workspace.activeGroup = ReaderLayoutGroup(sessionID: sessionID)
        }
    }

    func activateSessionForSplitEdit(
        sessionID: UUID,
        targetPane: ReaderPane,
        in workspace: inout WindowWorkspace
    ) -> UUID? {
        guard session(for: sessionID)?.isBlank == false else {
            activateSessionForTabNavigation(sessionID: sessionID, in: &workspace)
            return nil
        }
        guard var group = workspace.activeGroup else {
            workspace.activeGroup = ReaderLayoutGroup(sessionID: sessionID)
            return nil
        }
        if !group.root.paneIDs.contains(targetPane) {
            guard let first = group.root.paneIDs.first else { return nil }
            group.root = group.root.replacing(first, with: .split(id: UUID(), layout: .sideBySide, ratio: 0.5,
                                                               first: .pane(first), second: .pane(targetPane)))
        }
        let canonical = documentSessionID(for: sessionID)
        let occupied = group.sessionIDsByPane.contains {
            $0.key != targetPane && documentSessionID(for: $0.value) == canonical
        }
        let targetID: UUID
        if occupied {
            if let existingID = group.sessionIDsByPane[targetPane],
               session(for: existingID)?.tabSessionID == sessionID {
                targetID = existingID
            } else {
                guard let clone = duplicateSessionForSplitComparison(from: sessionID, tabSessionID: sessionID) else { return nil }
                targetID = clone
            }
        } else { targetID = sessionID }
        group.sessionIDsByPane[targetPane] = targetID
        group.focusedPane = targetPane
        group.zoomedPane = nil
        workspace.activeGroup = group
        return occupied ? targetID : nil
    }

    func pushRecentlyClosed(_ url: URL, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        windowWorkspaces[index].recentlyClosedURLs.removeAll { $0 == url }
        windowWorkspaces[index].recentlyClosedURLs.append(url)
        if windowWorkspaces[index].recentlyClosedURLs.count > Self.recentlyClosedLimit {
            windowWorkspaces[index].recentlyClosedURLs.removeFirst(
                windowWorkspaces[index].recentlyClosedURLs.count - Self.recentlyClosedLimit
            )
        }
    }

    func attach(sessionID: UUID, to windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        if windowWorkspaces[index].sessionIDs.contains(sessionID) == false {
            windowWorkspaces[index].sessionIDs.append(sessionID)
        }
    }

    func transferSession(
        _ sessionID: UUID,
        fromWorkspaceAt sourceIndex: Int,
        toWorkspaceAt destinationIndex: Int,
        readingSessionID: UUID? = nil
    ) -> Bool {
        guard sourceIndex != destinationIndex,
              windowWorkspaces.indices.contains(sourceIndex),
              windowWorkspaces.indices.contains(destinationIndex),
              let session = session(for: sessionID),
              session.isBlank == false else { return false }

        var source = windowWorkspaces[sourceIndex]
        var destination = windowWorkspaces[destinationIndex]
        guard let sessionIndex = source.sessionIDs.firstIndex(of: sessionID),
              destination.sessionIDs.contains(sessionID) == false else { return false }

        let readingSourceID = readingSessionID ?? self.readingSessionID(forTab: sessionID)
        if readingSourceID != sessionID, let readingSource = self.session(for: readingSourceID) {
            copyReadingState(from: readingSource, to: sessionID)
        }

        source.sessionIDs.remove(at: sessionIndex)
        source.selectedSessionIDs.remove(sessionID)
        source.continuousReadingState.orderedSessionIDs.removeAll { $0 == sessionID }
        clearSplitReferences(to: sessionID, in: &source)

        let preferredSourceSessionID = source.sessionIDs.isEmpty
            ? nil
            : source.sessionIDs[min(max(sessionIndex - 1, 0), source.sessionIDs.count - 1)]

        destination.sessionIDs.append(sessionID)
        destination.selectedSessionIDs = [sessionID]
        selectionAnchorIDsByWindow[destination.id] = sessionID
        activateSessionForTabNavigation(sessionID: sessionID, in: &destination)

        normalizeWorkspace(&source, preferredSessionID: preferredSourceSessionID)
        normalizeWorkspace(&destination, preferredSessionID: sessionID)
        windowWorkspaces[sourceIndex] = source
        windowWorkspaces[destinationIndex] = destination
        removeUnreferencedSessions()
        if readingSourceID != sessionID, let moved = self.session(for: sessionID) {
            persistReadingState(for: moved)
        }
        rebuildSearchIfNeeded(in: source.id)
        rebuildSearchIfNeeded(in: destination.id)
        return true
    }






    func isSessionReferencedInSplit(_ sessionID: UUID, workspace: WindowWorkspace) -> Bool {
        workspace.groups.contains { $0.sessionIDs.contains(sessionID) }
    }

    func clearSplitReferences(to sessionID: UUID, in workspace: inout WindowWorkspace) {
        let relatedIDs = Set(workspace.groups.flatMap(\.sessionIDs).filter {
            $0 == sessionID || session(for: $0)?.tabSessionID == sessionID
        }).union([sessionID])
        removeLayoutSessions(relatedIDs, from: &workspace)
    }

    func removeUnreferencedSessions() {
        let references = Set(windowWorkspaces.flatMap(\.referencedSessionIDs))
        let retained = references.union(references.map { documentSessionID(for: $0) })
        let removed = sessions.filter { !retained.contains($0.id) }
        sessions.removeAll { !retained.contains($0.id) }
        for session in removed {
            discardPDFDocumentCache(for: session.id)
            // Closing or replacing a pane can leave its tab open without a reader.
            if session.isEPUB, let tabID = session.tabSessionID, references.contains(tabID),
               displayedReadingSessionID(forTab: tabID) == nil {
                adoptComparison(session, for: tabID)
            }
        }
        sharedDocumentSources = sharedDocumentSources.filter { retained.contains($0.key) }
        syncPDFFileMonitor()
    }


    func syncPDFFileMonitor() {
        fileMonitor.replaceMonitoredURLs(
            with: Set(sessions.filter {
                $0.isPDF && sharedDocumentSources[$0.id] == nil
            }.map { $0.url.standardizedFileURL })
        )
    }

    func publicSessionID(for sessionID: UUID?, in workspace: WindowWorkspace) -> UUID? {
        guard let sessionID else { return nil }
        if workspace.sessionIDs.contains(sessionID) { return sessionID }
        if let tabID = session(for: sessionID)?.tabSessionID, workspace.sessionIDs.contains(tabID) { return tabID }
        let canonical = documentSessionID(for: sessionID)
        return workspace.sessionIDs.first { documentSessionID(for: $0) == canonical }
    }

    func normalizeAllWorkspaces() {
        guard windowWorkspaces.isEmpty == false else {
            windowWorkspaces = [WindowWorkspace()]
            return
        }
        for index in windowWorkspaces.indices {
            var workspace = windowWorkspaces[index]
            normalizeWorkspace(&workspace)
            windowWorkspaces[index] = workspace
        }
    }

    func normalizeWorkspace(_ workspace: inout WindowWorkspace, preferredSessionID: UUID? = nil) {
        let validIDs = Set(sessions.map(\.id))
        var seen = Set<UUID>()
        workspace.sessionIDs = workspace.sessionIDs.filter { validIDs.contains($0) && seen.insert($0).inserted }
        workspace.selectedSessionIDs.formIntersection(workspace.sessionIDs)
        if let anchorID = selectionAnchorIDsByWindow[workspace.id], !workspace.sessionIDs.contains(anchorID) {
            selectionAnchorIDsByWindow.removeValue(forKey: workspace.id)
        }
        workspace.continuousReadingState.orderedSessionIDs.removeAll {
            !workspace.sessionIDs.contains($0) || session(for: $0)?.isPDF != true
        }
        if workspace.continuousReadingState.orderedSessionIDs.count < 2 { workspace.continuousReadingState = ContinuousReadingState() }
        let invalid = workspace.referencedSessionIDs.subtracting(validIDs)
        removeLayoutSessions(invalid, from: &workspace)
        for groupIndex in workspace.groups.indices {
            let paneIDs = workspace.groups[groupIndex].root.paneIDs
            if !paneIDs.contains(workspace.groups[groupIndex].focusedPane) {
                workspace.groups[groupIndex].focusedPane = paneIDs[0]
            }
        }
        if workspace.activeGroup == nil, let sessionID = preferredSessionID.flatMap({ workspace.sessionIDs.contains($0) ? $0 : nil }) ?? workspace.sessionIDs.first {
            workspace.activeGroup = ReaderLayoutGroup(sessionID: sessionID)
        }
        if workspace.sessionIDs.isEmpty { workspace.groups = []; workspace.activeGroupID = nil }
        let tabs = Set(workspace.sessionIDs)
        workspace.documentMRU.removeAll { !tabs.contains($0) }
        applyEmptyWindowSidebarPolicy(&workspace)
    }

    /// Auto-collapse the outline for empty windows and restore it on first open
    /// unless the user explicitly toggled it while the window was empty.
    func applyEmptyWindowSidebarPolicy(_ workspace: inout WindowWorkspace) {
        if workspace.sessionIDs.isEmpty {
            if let explicitVisibility = workspace.outlineVisibilityWhileEmpty {
                workspace.isRightSidebarVisible = explicitVisibility
                return
            }
            if workspace.isRightSidebarVisible {
                workspace.isRightSidebarVisible = false
                outlineAutoHiddenWindowIDs.insert(workspace.id)
            }
        } else {
            if outlineAutoHiddenWindowIDs.remove(workspace.id) != nil {
                workspace.isRightSidebarVisible = true
            }
            workspace.outlineVisibilityWhileEmpty = nil
        }
    }

    func preferredOutlineVisibility(in workspace: WindowWorkspace) -> Bool {
        workspace.isRightSidebarVisible || outlineAutoHiddenWindowIDs.contains(workspace.id)
    }

    func recentDocumentEntries(in windowID: UUID) -> [DocumentSession] {
        guard let window = windowWorkspace(for: windowID) else { return [] }
        var seen = Set<UUID>()
        return (window.documentMRU + window.sessionIDs).compactMap { id in
            guard seen.insert(id).inserted, let document = session(for: id), !document.isBlank else { return nil }
            return document
        }
    }

    func readerLayout(in windowID: UUID) -> ReaderLayoutNode? {
        windowWorkspace(for: windowID)?.readerLayout
    }

    func readerPanes(in windowID: UUID) -> [ReaderPaneState] {
        guard let group = windowWorkspace(for: windowID)?.activeGroup else { return [] }
        return group.root.paneIDs.map { ReaderPaneState(id: $0, sessionID: group.sessionIDsByPane[$0]) }
    }

    func zoomedPane(in windowID: UUID) -> ReaderPane? {
        windowWorkspace(for: windowID)?.activeGroup?.zoomedPane
    }

    @discardableResult
    func splitPane(from pane: ReaderPane, layout: ReaderSplitLayout,
                   placement: ReaderSplitPlacement = .after,
                   sessionID: UUID? = nil, readingPosition: ReadingPosition? = nil,
                   in windowID: UUID) -> ReaderPane? {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup,
              group.root.paneIDs.contains(pane),
              let requestedID = sessionID ?? group.sessionIDsByPane[pane] else { return nil }
        let sourceID = sessionID != nil && readingPosition == nil
            ? readingSessionID(forTab: requestedID) : requestedID
        guard let source = session(for: sourceID), !source.isBlank else { return nil }
        do {
            let publicSession = try ensurePublicSession(documentAt: source.url, seed: source, in: windowID)
            let alreadyHasReader = windowWorkspaces[index].groups.contains {
                $0.sessionIDs.contains { $0 == publicSession.id || session(for: $0)?.tabSessionID == publicSession.id }
            }
            let readingSessionID: UUID
            if alreadyHasReader {
                guard let cloneID = duplicateSessionForSplitComparison(from: sourceID, tabSessionID: publicSession.id) else { return nil }
                readingSessionID = cloneID
            } else {
                readingSessionID = publicSession.id
                if readingSessionID != sourceID { copyReadingState(from: source, to: readingSessionID) }
            }
            if source.isPDF, let readingPosition, let readingIndex = sessions.firstIndex(where: { $0.id == readingSessionID }) {
                sessions[readingIndex].currentPageIndex = readingPosition.pageIndex
                sessions[readingIndex].lastReadPosition = readingPosition
                sessions[readingIndex].needsInitialReadingPosition = false
            }
            let newPane: ReaderPane = group.root.paneIDs.contains(.secondary) ? ReaderPane() : .secondary
            let firstNode: ReaderLayoutNode = placement == .before ? .pane(newPane) : .pane(pane)
            let secondNode: ReaderLayoutNode = placement == .before ? .pane(pane) : .pane(newPane)
            group.root = group.root.replacing(pane, with: .split(
                id: UUID(), layout: layout, ratio: 0.5, first: firstNode, second: secondNode))
            group.sessionIDsByPane[newPane] = readingSessionID
            group.focusedPane = newPane
            group.zoomedPane = nil
            windowWorkspaces[index].activeGroup = group
            syncSplitTabSelection(in: windowID)
            recordActiveDocument(in: windowID)
            syncPDFFileMonitor()
            rebuildSearchIfNeeded(in: windowID)
            notifyChange(.content, windowIDs: [windowID])
            return newPane
        } catch {
            Self.logger.error("Unable to split document: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    @discardableResult
    func dropSession(
        _ sessionID: UUID,
        from sourceWindowID: UUID,
        onto pane: ReaderPane,
        zone: ReaderPaneDropZone,
        readingPosition: ReadingPosition? = nil,
        in destinationWindowID: UUID
    ) -> Bool {
        guard let sourceIndex = windowWorkspaces.firstIndex(where: { $0.id == sourceWindowID }),
              let destinationIndex = windowWorkspaces.firstIndex(where: { $0.id == destinationWindowID }),
              let resolvedSessionID = publicSessionID(for: sessionID, in: windowWorkspaces[sourceIndex]),
              let draggedSession = session(for: resolvedSessionID),
              !draggedSession.isBlank else { return false }

        if sourceWindowID == destinationWindowID {
            if let layout = zone.splitLayout, let placement = zone.splitPlacement {
                return splitPane(
                    from: pane, layout: layout, placement: placement,
                    sessionID: resolvedSessionID, readingPosition: readingPosition, in: destinationWindowID
                ) != nil
            }
            let targetPane: ReaderPane? = windowWorkspaces[destinationIndex].isSplitEnabled ? pane : nil
            activateTab(sessionID: resolvedSessionID, in: destinationWindowID, targetPane: targetPane)
            return true
        }

        // Cross-window drop: verify destination split target before mutating the source window.
        if zone != .center {
            guard let group = windowWorkspaces[destinationIndex].activeGroup,
                  group.root.paneIDs.contains(pane),
                  let paneSessionID = group.sessionIDsByPane[pane],
                  session(for: paneSessionID)?.isBlank == false else { return false }
        }

        var source = windowWorkspaces[sourceIndex]
        guard let tabIndex = source.sessionIDs.firstIndex(of: resolvedSessionID) else { return false }
        let readingSourceID = sessionID == resolvedSessionID ? self.readingSessionID(forTab: resolvedSessionID) : sessionID
        let movedPosition = readingPosition ?? session(for: readingSourceID)?.readingLocation.pdfPosition
        if readingSourceID != resolvedSessionID, let readingSource = session(for: readingSourceID) {
            copyReadingState(from: readingSource, to: resolvedSessionID)
        }

        source.sessionIDs.remove(at: tabIndex)
        source.selectedSessionIDs.remove(resolvedSessionID)
        source.continuousReadingState.orderedSessionIDs.removeAll { $0 == resolvedSessionID }
        clearSplitReferences(to: resolvedSessionID, in: &source)
        let preferredSourceSessionID = source.sessionIDs.isEmpty
            ? nil
            : source.sessionIDs[min(max(tabIndex - 1, 0), source.sessionIDs.count - 1)]
        normalizeWorkspace(&source, preferredSessionID: preferredSourceSessionID)
        windowWorkspaces[sourceIndex] = source

        let normalizedURL = draggedSession.url.standardizedFileURL
        let destinationTabID: UUID
        if let existingTabID = windowWorkspaces[destinationIndex].sessionIDs.first(where: {
            session(for: $0)?.url.standardizedFileURL == normalizedURL
        }) {
            destinationTabID = existingTabID
        } else {
            windowWorkspaces[destinationIndex].sessionIDs.append(resolvedSessionID)
            destinationTabID = resolvedSessionID
        }

        let succeeded: Bool
        if let layout = zone.splitLayout, let placement = zone.splitPlacement {
            // A second window can already have this book at a different chapter and text size.
            let splitSourceID = draggedSession.isEPUB ? readingSourceID : destinationTabID
            succeeded = splitPane(
                from: pane, layout: layout, placement: placement,
                sessionID: splitSourceID, readingPosition: movedPosition, in: destinationWindowID
            ) != nil
        } else {
            let targetPane: ReaderPane? = windowWorkspaces[destinationIndex].isSplitEnabled ? pane : nil
            activateTab(sessionID: destinationTabID, in: destinationWindowID, targetPane: targetPane)
            succeeded = true
        }

        removeUnreferencedSessions()
        if readingSourceID != resolvedSessionID, let moved = session(for: resolvedSessionID) {
            persistReadingState(for: moved)
        }
        rebuildSearchIfNeeded(in: sourceWindowID)
        rebuildSearchIfNeeded(in: destinationWindowID)
        notifyChange(.content, windowIDs: [sourceWindowID, destinationWindowID])
        return succeeded
    }

    @discardableResult
    func movePane(
        _ source: ReaderPane,
        onto target: ReaderPane,
        zone: ReaderPaneDropZone,
        in windowID: UUID
    ) -> Bool {
        guard source != target,
              let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup,
              group.root.paneIDs.contains(source),
              group.root.paneIDs.contains(target) else { return false }
        let updatedRoot: ReaderLayoutNode
        if let layout = zone.splitLayout, let placement = zone.splitPlacement {
            guard let moved = group.root.moving(source, to: target, layout: layout, placement: placement),
                  !moved.hasSameStructure(as: group.root) else { return false }
            updatedRoot = moved
        } else {
            updatedRoot = group.root.swapping(source, target)
        }
        group.root = updatedRoot
        group.focusedPane = source
        group.zoomedPane = nil
        windowWorkspaces[index].activeGroup = group
        syncSplitTabSelection(in: windowID)
        recordActiveDocument(in: windowID)
        rebuildSearchIfNeeded(in: windowID)
        notifyChange(.content, windowIDs: [windowID])
        return true
    }

    @discardableResult
    func splitPane(from pane: ReaderPane, layout: ReaderSplitLayout, documentAt url: URL,
                   in windowID: UUID) throws -> ReaderPane? {
        guard readerPanes(in: windowID).contains(where: { $0.id == pane && $0.sessionID != nil }) else { return nil }
        let target = try ensurePublicSession(documentAt: url, seed: nil, in: windowID)
        return splitPane(from: pane, layout: layout, sessionID: target.id, in: windowID)
    }

    /// A tab can remain open after its original reader has been replaced by a comparison pane.
    func readingSessionID(forTab sessionID: UUID) -> UUID {
        displayedReadingSessionID(forTab: sessionID) ?? sessionID
    }

    private func displayedReadingSessionID(forTab sessionID: UUID) -> UUID? {
        guard let workspace = windowWorkspaces
            .first(where: { $0.sessionIDs.contains(sessionID) }) else { return nil }
        for group in workspace.groups.reversed() {
            let matches: (UUID) -> Bool = { id in
                id == sessionID || self.session(for: id)?.tabSessionID == sessionID
            }
            if let focused = group.sessionIDsByPane[group.focusedPane], matches(focused) { return focused }
            if let displayed = group.sessionIDs.first(where: matches) { return displayed }
        }
        return nil
    }

    private func preserveClosingComparison(for tabID: UUID) {
        let readingID = readingSessionID(forTab: tabID)
        guard readingID != tabID, let comparison = session(for: readingID) else { return }
        adoptComparison(comparison, for: tabID)
    }

    private func adoptComparison(_ comparison: DocumentSession, for tabID: UUID) {
        // Tab navigation can remove the comparison before its debounced scroll write.
        if let state = comparison.epub, let pending = state.pendingScrollPosition?() {
            state.position = pending
        }
        copyReadingState(from: comparison, to: tabID)
        // Only the public tab can update the per-file bookmark after the comparison disappears.
        if comparison.isEPUB, let tab = session(for: tabID) { persistReadingState(for: tab) }
    }

    @discardableResult
    func closePane(_ pane: ReaderPane, in windowID: UUID) -> Bool {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup,
              group.root.paneIDs.count > 1, group.root.paneIDs.contains(pane) else { return false }
        group.removePane(pane)
        windowWorkspaces[index].activeGroup = group
        removeUnreferencedSessions()
        syncSplitTabSelection(in: windowID)
        recordActiveDocument(in: windowID)
        rebuildSearchIfNeeded(in: windowID)
        notifyChange(.content, windowIDs: [windowID])
        return true
    }

    func updateSplitRatio(_ ratio: Double, splitID: UUID, in windowID: UUID) {
        guard ratio.isFinite, ratio > 0, ratio < 1,
              let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup else { return }
        let root = group.root.updatingRatio(ratio, splitID: splitID)
        guard root != group.root else { return }
        group.root = root
        windowWorkspaces[index].activeGroup = group
        persistDocumentStoreState()
    }

    func equalizeSplitRatios(in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup,
              group.root.paneIDs.count > 1 else { return }
        let updated = group.root.equalizingRatios()
        guard updated != group.root else { return }
        group.root = updated
        windowWorkspaces[index].activeGroup = group
        notifyChange(.content, windowIDs: [windowID])
    }

    func togglePaneZoom(in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              var group = windowWorkspaces[index].activeGroup,
              group.root.paneIDs.count > 1 else { return }
        group.zoomedPane = group.zoomedPane == nil ? group.focusedPane : nil
        windowWorkspaces[index].activeGroup = group
        notifyChange(.tabs, windowIDs: [windowID], persistState: false)
    }


    func sharedDocumentSessionID(for sessionID: UUID) -> UUID? {
        guard sessions.contains(where: { $0.id == sessionID }) else { return nil }
        return documentSessionID(for: sessionID)
    }

    func syncSplitTabSelection(in windowID: UUID) {
        guard let window = windowWorkspace(for: windowID), window.selectedSessionIDs.count <= 1,
              let tab = publicSessionID(for: window.activeSessionID, in: window) else { return }
        selectSessions([tab], in: windowID, notify: false)
    }

    func recordActiveDocument(in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              let sessionID = publicSessionID(for: windowWorkspaces[index].activeSessionID,
                                              in: windowWorkspaces[index]),
              session(for: sessionID)?.isBlank == false else { return }
        windowWorkspaces[index].documentMRU.removeAll { $0 == sessionID }
        windowWorkspaces[index].documentMRU.insert(sessionID, at: 0)
    }

    func ensurePublicSession(documentAt url: URL, seed: DocumentSession?, in windowID: UUID) throws -> DocumentSession {
        guard let windowIndex = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else {
            throw DocumentStoreError.unreadableDocument(url)
        }
        let normalizedURL = Self.normalizedDocumentURL(url)
        if let existing = sessions(in: windowID).first(where: { !$0.isBlank && Self.normalizedDocumentURL($0.url) == normalizedURL }) {
            return existing
        }
        let newSession = try makeSession(documentAt: normalizedURL, seedState: seed)
        let canonical = sessions.first {
            !$0.isBlank && sharedDocumentSources[$0.id] == nil && Self.normalizedDocumentURL($0.url) == normalizedURL
        }?.id
        sessions.append(newSession)
        if let canonical { sharedDocumentSources[newSession.id] = canonical }
        windowWorkspaces[windowIndex].sessionIDs.append(newSession.id)
        recentDocumentURLs = (try? recentFilesStore.recordOpen(for: [normalizedURL])) ?? recentDocumentURLs
        noteRecentDocumentURL?(normalizedURL)
        return newSession
    }

    func removeLayoutSessions(_ sessionIDs: Set<UUID>, from workspace: inout WindowWorkspace) {
        for index in workspace.groups.indices.reversed() {
            var group = workspace.groups[index]
            let panes = group.root.paneIDs.filter { group.sessionIDsByPane[$0].map(sessionIDs.contains) == true }
            for pane in panes {
                if group.root.paneIDs.count == 1 {
                    workspace.groups.remove(at: index)
                    break
                }
                group.removePane(pane)
            }
            if workspace.groups.indices.contains(index), workspace.groups[index].id == group.id {
                workspace.groups[index] = group
            }
        }
        if workspace.groups.contains(where: { $0.id == workspace.activeGroupID }) == false {
            workspace.activeGroupID = nil
        }
    }
}
