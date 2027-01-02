import AppKit
import Foundation
import os
import PDFKit

enum TabPresentationMode: String, CaseIterable, Codable, Sendable {
    case verticalSidebar
    case horizontalTitlebar
}

extension Notification.Name {
    static let highlightPreferencesDidChange = Notification.Name("Serein.highlightPreferencesDidChange")
    static let documentStoreDidChange = Notification.Name("DocumentStore.didChange")
}

struct DocumentStoreChange: OptionSet, Sendable {
    let rawValue: Int

    static let sidebarVisibility = DocumentStoreChange(rawValue: 1 << 0)
    static let rightSidebarMode = DocumentStoreChange(rawValue: 1 << 1)
    static let content = DocumentStoreChange(rawValue: 1 << 2)
    /// Page/zoom/reading-position writeback; does not reshape tabs or search results.
    static let readingPosition = DocumentStoreChange(rawValue: 1 << 3)
    static let search = DocumentStoreChange(rawValue: 1 << 4)
    static let annotations = DocumentStoreChange(rawValue: 1 << 5)
    static let recentFiles = DocumentStoreChange(rawValue: 1 << 6)
    static let appearance = DocumentStoreChange(rawValue: 1 << 7)
    static let tabs = DocumentStoreChange(rawValue: 1 << 8)
    static let all: DocumentStoreChange = [
        .sidebarVisibility,
        .rightSidebarMode,
        .content,
        .readingPosition,
        .search,
        .annotations,
        .recentFiles,
        .appearance,
        .tabs,
    ]

    static let notificationUserInfoKey = "DocumentStore.change"
    static let windowIDsUserInfoKey = "DocumentStore.windowIDs"
    static let sessionIDsUserInfoKey = "DocumentStore.sessionIDs"
    static let annotationPagesUserInfoKey = "DocumentStore.annotationPages"

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    func containsOnly(_ changes: DocumentStoreChange) -> Bool {
        rawValue != 0 && (rawValue & ~changes.rawValue) == 0
    }
}

extension Notification {
    var documentStoreChange: DocumentStoreChange {
        guard let rawValue = userInfo?[DocumentStoreChange.notificationUserInfoKey] as? Int else {
            return .all
        }
        return DocumentStoreChange(rawValue: rawValue)
    }

    var isOnlySidebarVisibilityChange: Bool {
        let change = documentStoreChange
        // Moving tabs between sidebar and titlebar changes chrome only; readers
        // must preserve their live anchor and reflow with the sidebar in one pass.
        return change.contains(.sidebarVisibility) && change.containsOnly([.sidebarVisibility, .tabs])
    }

    var isOnlyRightSidebarModeChange: Bool {
        documentStoreChange.containsOnly(.rightSidebarMode)
    }

    var isOnlySidebarChromeChange: Bool {
        documentStoreChange.containsOnly([.sidebarVisibility, .rightSidebarMode]) || isOnlySidebarVisibilityChange
    }

    var isOnlyReadingPositionChange: Bool {
        documentStoreChange.containsOnly(.readingPosition)
    }

    /// Chrome or reading-position only: tabs / search lists can skip full rebuild.
    var isLightweightStoreChange: Bool {
        documentStoreChange.containsOnly([.sidebarVisibility, .rightSidebarMode, .readingPosition, .search])
    }

    /// An empty set is a save/status change. A missing set invalidates all pages.
    var annotationPages: IndexSet? {
        userInfo?[DocumentStoreChange.annotationPagesUserInfoKey] as? IndexSet
    }

    func affects(windowID: UUID) -> Bool {
        guard let windowIDs = userInfo?[DocumentStoreChange.windowIDsUserInfoKey] as? Set<UUID> else {
            return true
        }
        return windowIDs.contains(windowID)
    }

    func affects(sessionID: UUID) -> Bool {
        guard let sessionIDs = userInfo?[DocumentStoreChange.sessionIDsUserInfoKey] as? Set<UUID> else {
            return true
        }
        return sessionIDs.contains(sessionID)
    }
}

@MainActor
final class DocumentStore {
    let persistence: DocumentStorePersistence
    let readingStateStore: ReadingStateStore
    let recentFilesStore: RecentFilesStore
    var appConfiguration: AppConfiguration
    var sessions: [DocumentSession] = []
    var recentDocumentURLs: [URL] = []
    var windowWorkspaces: [WindowWorkspace]
    var sharedDocumentSources: [UUID: UUID] = [:]
    var selectionAnchorIDsByWindow: [UUID: UUID] = [:]
    /// Windows whose outline pane the empty-window policy auto-collapsed.
    /// Cleared when the user explicitly touches visibility while empty, or when
    /// the first session opens (which restores the pane).
    var outlineAutoHiddenWindowIDs: Set<UUID> = []
    var pdfDocumentCache: [UUID: PDFDocument] = [:]
    let mathPages = MathPageCache()
    var pdfDocumentRecency: [UUID] = []
    var searchSnapshots: [UUID: SearchSnapshot] = [:]
    var searchOperations: [UUID: DocumentSearchOperation] = [:]
    var outlineSnapshots: [UUID: [OutlineNode]] = [:]
    var searchOptionsByWindowID: [UUID: SearchOptions] = [:]
    let fileMonitor = PDFFileMonitor()
    var memoryPressureSource: DispatchSourceMemoryPressure?
    var hasPendingPersistedState = false
    var pendingSnapshotWorkItem: DispatchWorkItem?
    static let recentlyClosedLimit = 10
    static let livePDFDocumentLimit = 4
    static let highlightedSearchSelectionLimit = 1_000
    static let undoStackLimit = 50
    var noteRecentDocumentURL: ((URL) -> Void)?
    var onPDFToolbarChange: ((PDFToolbarOptions) -> Void)?

    init(
        persistence: DocumentStorePersistence = UserDefaultsDocumentStorePersistence(),
        readingStateStore: ReadingStateStore = UserDefaultsReadingStateStore(),
        recentFilesStore: RecentFilesStore = UserDefaultsRecentFilesStore(),
        appConfiguration: AppConfiguration = .default
    ) {
        self.persistence = persistence
        self.readingStateStore = readingStateStore
        self.recentFilesStore = recentFilesStore
        self.appConfiguration = appConfiguration
        self.windowWorkspaces = [
            WindowWorkspace(
                leftSidebarWidth: appConfiguration.layout.leftSidebarWidth,
                rightSidebarWidth: appConfiguration.layout.rightSidebarWidth
            ),
        ]
        applyEmptyWindowSidebarPolicy(&windowWorkspaces[0])
        recentDocumentURLs = (try? recentFilesStore.loadRecentFiles()) ?? []
        fileMonitor.onChange = { [weak self] url in
            self?.refreshExternallyChangedFile(at: url)
        }
        let memoryPressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        memoryPressureSource.setEventHandler { [weak self] in
            self?.mathPages.invalidate()
            self?.discardCleanBackgroundDocuments()
        }
        memoryPressureSource.resume()
        self.memoryPressureSource = memoryPressureSource
    }

    var defaultWindowID: UUID {
        if let window = windowWorkspaces.first { return window.id }
        return createWindow()
    }

    var activeSessionID: UUID? {
        activeSessionID(in: defaultWindowID)
    }

    var activeSession: DocumentSession? {
        activeSession(in: defaultWindowID)
    }

    var tabPresentationMode: TabPresentationMode {
        windowWorkspace(for: defaultWindowID)?.tabPresentationMode ?? .verticalSidebar
    }

    func tabPresentationMode(in windowID: UUID) -> TabPresentationMode {
        windowWorkspace(for: windowID)?.tabPresentationMode ?? .verticalSidebar
    }

    func navigatorPosition(in windowID: UUID) -> NavigatorPosition {
        windowWorkspace(for: windowID)?.navigatorPosition ?? .right
    }

    func stacksSidebars(in windowID: UUID) -> Bool {
        windowWorkspace(for: windowID)?.stacksSidebars == true
    }

    func setNavigatorPosition(_ position: NavigatorPosition, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              navigatorPosition(in: windowID) != position else { return }
        windowWorkspaces[index].navigatorPosition = position
        notifyChange(.sidebarVisibility, windowIDs: [windowID])
    }

    func setStacksSidebars(_ stacked: Bool, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              stacksSidebars(in: windowID) != stacked else { return }
        windowWorkspaces[index].stacksSidebars = stacked
        notifyChange(.sidebarVisibility, windowIDs: [windowID])
    }

    func setStackedTabsFraction(_ fraction: CGFloat, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              (0...1).contains(fraction), windowWorkspaces[index].stackedTabsFraction != fraction else { return }
        windowWorkspaces[index].stackedTabsFraction = fraction
        persistDocumentStoreState()
    }

    var isLeftSidebarVisible: Bool {
        windowWorkspace(for: defaultWindowID)?.isLeftSidebarVisible ?? true
    }

    func isLeftSidebarVisible(in windowID: UUID) -> Bool {
        windowWorkspace(for: windowID)?.isLeftSidebarVisible ?? true
    }

    var isRightSidebarVisible: Bool {
        windowWorkspace(for: defaultWindowID)?.isRightSidebarVisible ?? true
    }

    func isRightSidebarVisible(in windowID: UUID) -> Bool {
        windowWorkspace(for: windowID)?.isRightSidebarVisible ?? true
    }

    /// True only when the outline *pane content* is on screen (sidebar open + Outline mode).
    /// Pages / Search / Annotations leave room for the floating outline rail.
    func isOutlineSidebarVisible(in windowID: UUID) -> Bool {
        guard let workspace = windowWorkspace(for: windowID),
              workspace.isRightSidebarVisible else { return false }
        return rightSidebarMode(in: windowID) == .outline
    }

    func sidebarWidths(in windowID: UUID) -> (left: CGFloat, right: CGFloat) {
        guard let workspace = windowWorkspace(for: windowID) else {
            return (appConfiguration.layout.leftSidebarWidth, appConfiguration.layout.rightSidebarWidth)
        }
        return (
            workspace.leftSidebarWidth ?? appConfiguration.layout.leftSidebarWidth,
            workspace.rightSidebarWidth ?? appConfiguration.layout.rightSidebarWidth
        )
    }

    func windowFrame(in windowID: UUID) -> WindowFrame? {
        windowWorkspace(for: windowID)?.windowFrame
    }

    var recentlyClosedURLs: [URL] {
        windowWorkspace(for: defaultWindowID)?.recentlyClosedURLs ?? []
    }

    func recentlyClosedURLs(in windowID: UUID) -> [URL] {
        windowWorkspace(for: windowID)?.recentlyClosedURLs ?? []
    }

    func windowIDs() -> [UUID] {
        windowWorkspaces.map(\.id)
    }

    func windowWorkspace(for windowID: UUID) -> WindowWorkspace? {
        windowWorkspaces.first { $0.id == windowID }
    }

    func sessions(in windowID: UUID) -> [DocumentSession] {
        guard let workspace = windowWorkspace(for: windowID) else { return [] }
        return workspace.sessionIDs.compactMap(session(for:))
    }

    func sessionCount(in windowID: UUID) -> Int {
        windowWorkspace(for: windowID)?.sessionIDs.count ?? 0
    }

    func exclusiveDirtySessions(in windowID: UUID) -> [DocumentSession] {
        guard let window = windowWorkspace(for: windowID) else { return [] }
        let ownersInWindow = documentOwners(in: [window])
        let ownersElsewhere = documentOwners(in: windowWorkspaces.filter { $0.id != windowID })
        return sessions.filter { $0.isDirty && ownersInWindow.contains($0.id) && !ownersElsewhere.contains($0.id) }
    }

    func documentOwners(in windows: [WindowWorkspace]) -> Set<UUID> {
        Set(windows.flatMap(\.referencedSessionIDs)
            .map { documentSessionID(for: $0) })
    }

    func activeSessionID(in windowID: UUID) -> UUID? {
        windowWorkspace(for: windowID)?.activeSessionID
    }

    func activeSession(in windowID: UUID) -> DocumentSession? {
        guard let sessionID = activeSessionID(in: windowID) else { return nil }
        return session(for: sessionID)
    }

    func displayedSessionID(for pane: ReaderPane, in windowID: UUID) -> UUID? {
        windowWorkspace(for: windowID)?.activeGroup?.sessionIDsByPane[pane]
    }

    func publicSessionID(forDisplayedSessionID sessionID: UUID, in windowID: UUID) -> UUID? {
        guard let workspace = windowWorkspace(for: windowID) else { return nil }
        return publicSessionID(for: sessionID, in: workspace)
    }

    func focusedPane(in windowID: UUID) -> ReaderPane {
        windowWorkspace(for: windowID)?.focusedPane ?? .primary
    }

    func isSplitEnabled(in windowID: UUID) -> Bool {
        windowWorkspace(for: windowID)?.isSplitEnabled ?? false
    }

    func splitLayout(in windowID: UUID) -> ReaderSplitLayout {
        windowWorkspace(for: windowID)?.splitLayout ?? .sideBySide
    }

    func splitPair(in windowID: UUID) -> ReaderSplitPair? {
        windowWorkspace(for: windowID)?.splitPair
    }

    func splitCandidateSessions(in windowID: UUID) -> [DocumentSession] {
        guard let workspace = windowWorkspace(for: windowID),
              workspace.isSplitEnabled,
              workspace.secondarySessionID == nil,
              let primarySessionID = workspace.primarySessionID,
              let primarySession = session(for: primarySessionID),
              primarySession.isBlank == false else { return [] }

        let candidateIDs = [primarySessionID] + workspace.sessionIDs.filter { $0 != primarySessionID }
        return candidateIDs.compactMap { candidateID in
            guard let candidate = session(for: candidateID),
                  candidate.isBlank == false else { return nil }
            return candidate
        }
    }

    func rightSidebarMode(in windowID: UUID) -> RightSidebarMode {
        let mode = windowWorkspace(for: windowID)?.rightSidebarMode ?? .outline
        if let session = activeSession(in: windowID), !mode.supports(session) { return .outline }
        return mode
    }

    func searchQuery(in windowID: UUID) -> String {
        windowWorkspace(for: windowID)?.searchQuery ?? ""
    }

    func searchScope(in windowID: UUID) -> SearchScope {
        windowWorkspace(for: windowID)?.searchScope ?? .currentDocument
    }

    func searchOptions(in windowID: UUID) -> SearchOptions {
        searchOptionsByWindowID[windowID] ?? .default
    }

    static func normalizedDocumentURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    func session(for id: UUID) -> DocumentSession? {
        guard var session = sessions.first(where: { $0.id == id }) else { return nil }
        if let sourceID = sharedDocumentSources[id],
           let source = sessions.first(where: { $0.id == sourceID }) {
            session.edits = source.edits
            session.annotationGeneration = source.annotationGeneration
            session.needsFullTextWrite = source.needsFullTextWrite
            session.annotationSavePolicy = source.annotationSavePolicy
            session.annotationCache = source.annotationCache
            session.isAnnotationCacheLoaded = source.isAnnotationCacheLoaded
            session.undoStack = source.undoStack
            session.redoStack = source.redoStack
        }
        return session
    }

    func documentSessionID(for sessionID: UUID) -> UUID {
        sharedDocumentSources[sessionID] ?? sessionID
    }

    func isPDFDocumentLoaded(for sessionID: UUID) -> Bool {
        loadedPDFDocument(for: sessionID) != nil
    }

    func loadedPDFDocument(for sessionID: UUID) -> PDFDocument? {
        pdfDocumentCache[documentSessionID(for: sessionID)]
    }

    func discardCleanBackgroundDocuments() {
        let pinned = pinnedPDFDocumentIDs()
        let victims = pdfDocumentCache.keys.filter { sessionID in
            guard pinned.contains(sessionID) == false,
                  let session = session(for: sessionID) else { return false }
            return session.isDirty == false
        }
        for sessionID in victims {
            discardPDFDocumentCache(for: sessionID)
        }
    }

    @discardableResult
    func pdfDocument(for sessionID: UUID) throws -> PDFDocument {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else {
            throw DocumentStoreError.missingSession(sessionID)
        }
        guard sessions[sessionIndex].isBlank == false else {
            throw DocumentStoreError.blankSession(sessionID)
        }
        guard sessions[sessionIndex].isPDF else {
            throw DocumentStoreError.unreadableDocument(sessions[sessionIndex].url)
        }
        if let sourceID = sharedDocumentSources[sessionID] {
            let document = try pdfDocument(for: sourceID)
            sessions[sessionIndex].pageCount = document.pageCount
            if sessions[sessionIndex].firstPagePosition == nil, let firstPage = document.page(at: 0) {
                sessions[sessionIndex].firstPagePosition = ReadingPosition.pageTop(pageIndex: 0, pageBounds: firstPage.bounds(for: .cropBox))
            }
            clampReadingPositionIfNeeded(for: sessionIndex, in: document)
            return document
        }
        if let document = pdfDocumentCache[sessionID] {
            touchPDFDocument(sessionID)
            return document
        }

        let url = sessions[sessionIndex].url
        guard let document = PDFDocument(url: url) else {
            throw DocumentStoreError.unreadableDocument(url)
        }

        HighlightService.prepareAnnotations(in: document)

        pdfDocumentCache[sessionID] = document
        touchPDFDocument(sessionID)
        sessions[sessionIndex].pageCount = document.pageCount
        sessions[sessionIndex].fileSnapshot = PDFFileSnapshot(url: url)
        if sessions[sessionIndex].firstPagePosition == nil,
           let firstPage = document.page(at: 0) {
            sessions[sessionIndex].firstPagePosition = ReadingPosition.pageTop(
                pageIndex: 0,
                pageBounds: firstPage.bounds(for: .cropBox)
            )
        }
        clampReadingPositionIfNeeded(for: sessionIndex, in: document)
        prunePDFDocumentCache()
        return document
    }

    func outlineTree(for sessionID: UUID) -> [OutlineNode] {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return [] }
        guard sessions[sessionIndex].isBlank == false else { return [] }
        if sessions[sessionIndex].isEPUB || sessions[sessionIndex].isOutlineLoaded {
            return sessions[sessionIndex].outlineTree
        }
        guard let document = try? pdfDocument(for: sessionID) else { return [] }
        let outlineTree = OutlineExtractor.extract(from: document).withSourceSessionID(sessionID)
        sessions[sessionIndex].outlineTree = outlineTree
        sessions[sessionIndex].isOutlineLoaded = true
        return outlineTree
    }

    func outlineTreeForSidebar(in windowID: UUID) -> [OutlineNode] {
        if let cached = outlineSnapshots[windowID] {
            return cached
        }
        guard let workspace = windowWorkspace(for: windowID) else { return [] }
        if workspace.continuousReadingState.isEnabled {
            let roots: [OutlineNode] = workspace.continuousReadingState.orderedSessionIDs.compactMap { sessionID in
                guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return nil }
                if sessions[sessionIndex].firstPagePosition == nil {
                    _ = try? pdfDocument(for: sessionID)
                }
                guard let firstPosition = sessions[sessionIndex].firstPagePosition else { return nil }
                return OutlineNode(
                    title: sessions[sessionIndex].title,
                    destination: .pdf(firstPosition),
                    children: outlineTree(for: sessionID),
                    sourceSessionID: sessionID,
                    isDocumentRoot: true
                )
            }
            outlineSnapshots[windowID] = roots
            return roots
        }

        guard let sessionID = workspace.activeSessionID else { return [] }
        let roots = outlineTree(for: sessionID)
        outlineSnapshots[windowID] = roots
        return roots
    }

    func refreshExternallyChangedFile(at url: URL) {
        let normalizedURL = url.standardizedFileURL
        let matchingIndexes = sessions.indices.filter {
            sessions[$0].isPDF && sessions[$0].url.standardizedFileURL == normalizedURL
        }
        guard matchingIndexes.isEmpty == false,
              let snapshot = PDFFileSnapshot(url: normalizedURL),
              matchingIndexes.contains(where: {
                  sharedDocumentSources[sessions[$0].id] == nil && sessions[$0].fileSnapshot != snapshot
              }) else { return }

        guard matchingIndexes.allSatisfy({ sessions[$0].isDirty == false }) else { return }

        let invalidatedSessionIDs = Set(matchingIndexes.map { sessions[$0].id })
        for index in matchingIndexes {
            invalidateCleanSessionAfterExternalChange(at: index, snapshot: snapshot)
        }
        invalidateSearchSnapshots(referencing: invalidatedSessionIDs)
        notifyChange(.content, sessionIDs: invalidatedSessionIDs)
    }

    func updateCurrentPage(index: Int, for sessionID: UUID) {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
              let document = try? pdfDocument(for: sessionID),
              let page = document.page(at: index) else { return }
        let position = ReadingPosition.pageTop(
            pageIndex: index,
            pageBounds: page.bounds(for: .cropBox)
        )
        guard sessions[sessionIndex].currentPageIndex != index ||
                sessions[sessionIndex].lastReadPosition != position else { return }

        sessions[sessionIndex].currentPageIndex = index
        sessions[sessionIndex].lastReadPosition = position
        sessions[sessionIndex].needsInitialReadingPosition = false
        persistReadingState(for: sessions[sessionIndex])
        notifyChange(.readingPosition, sessionIDs: [sessionID])
    }

    func setDisplayMode(_ mode: ReaderDisplayMode, for sessionID: UUID) {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[sessionIndex].isPDF, sessions[sessionIndex].displayMode != mode else { return }
        sessions[sessionIndex].displayMode = mode
        if mode.usesBookLayout {
            sessions[sessionIndex].isHorizontalPanLocked = false
        }
        persistReadingState(for: sessions[sessionIndex])
        notifyChange(.content, sessionIDs: [sessionID])
    }

    func effectiveHorizontalPanLock(for session: DocumentSession) -> Bool {
        session.isPDF && !session.displayMode.usesBookLayout &&
            (appConfiguration.reader.globalHorizontalPanLock || session.isHorizontalPanLocked)
    }

    func setHorizontalPanLocked(_ enabled: Bool, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].isPDF,
              !enabled || !sessions[index].displayMode.usesBookLayout,
              sessions[index].isHorizontalPanLocked != enabled else { return }
        sessions[index].isHorizontalPanLocked = enabled
        persistReadingState(for: sessions[index])
        notifyChange(.content, sessionIDs: [sessionID])
    }

    func toggleDisplayModeContinuity(for sessionID: UUID) {
        guard let session = session(for: sessionID) else { return }
        setDisplayMode(session.displayMode.toggledContinuity, for: sessionID)
    }

    func setScaleMode(_ mode: ReaderScaleMode, scaleFactor: CGFloat, for sessionID: UUID) {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }), sessions[sessionIndex].isPDF else { return }
        let previousMode = sessions[sessionIndex].scaleMode
        let modeChanged = previousMode != mode
        let scaleChanged = abs(sessions[sessionIndex].zoomScale - scaleFactor) > 0.001
        let needsUpdate = modeChanged || scaleChanged
        guard needsUpdate else { return }

        sessions[sessionIndex].scaleMode = mode
        sessions[sessionIndex].zoomScale = scaleFactor
        if modeChanged, appConfiguration.reader.autoLockAfterFitTextWidth {
            // Only mode transitions change Lock so a manual unlock survives page refits.
            if mode == .fitTextWidth {
                sessions[sessionIndex].isHorizontalPanLocked = !sessions[sessionIndex].displayMode.usesBookLayout
            } else if previousMode == .fitTextWidth {
                sessions[sessionIndex].isHorizontalPanLocked = false
            }
        }
        persistReadingState(for: sessions[sessionIndex])
        if modeChanged {
            notifyChange(.content, sessionIDs: [sessionID])
        } else if mode == .manual {
            notifyChange(.readingPosition, sessionIDs: [sessionID])
        }
    }

    func setOverviewPageWidth(_ width: CGFloat, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].overviewPageWidth != width else { return }
        sessions[index].overviewPageWidth = width
        persistReadingState(for: sessions[index])
    }

    func updateReadingPosition(_ position: ReadingPosition, scaleFactor: CGFloat, for sessionID: UUID) {
        guard let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }), sessions[sessionIndex].isPDF else { return }
        let session = sessions[sessionIndex]
        let pageChanged = session.currentPageIndex != position.pageIndex
        let scaleChanged = abs(session.zoomScale - scaleFactor) > 0.001
        let needsUpdate = session.lastReadPosition != position || pageChanged || scaleChanged
        guard needsUpdate else { return }

        sessions[sessionIndex].currentPageIndex = position.pageIndex
        sessions[sessionIndex].lastReadPosition = position
        sessions[sessionIndex].needsInitialReadingPosition = false
        sessions[sessionIndex].zoomScale = scaleFactor
        persistReadingState(for: sessions[sessionIndex])
        if pageChanged || scaleChanged {
            notifyChange(.readingPosition, sessionIDs: [sessionID])
        }
    }

    func setBothSidebarsVisible(_ visible: Bool, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        windowWorkspaces[index].isLeftSidebarVisible = visible && windowWorkspaces[index].tabPresentationMode == .verticalSidebar
        windowWorkspaces[index].isRightSidebarVisible = visible
        windowWorkspaces[index].openedNavigatorForSearch = nil
        notifyChange(.sidebarVisibility, windowIDs: [windowID])
    }

    func setLeftSidebarVisible(_ isVisible: Bool) {
        setLeftSidebarVisible(isVisible, in: defaultWindowID)
    }

    func setLeftSidebarVisible(_ isVisible: Bool, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].tabPresentationMode == .verticalSidebar,
              windowWorkspaces[index].isLeftSidebarVisible != isVisible else { return }
        windowWorkspaces[index].isLeftSidebarVisible = isVisible
        notifyChange(.sidebarVisibility, windowIDs: [windowID])
    }

    func setRightSidebarVisible(_ isVisible: Bool) {
        setRightSidebarVisible(isVisible, in: defaultWindowID)
    }

    func setRightSidebarVisible(_ isVisible: Bool, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        let explicitlyControlsOutline = windowWorkspaces[index].sessionIDs.isEmpty
        let clearsAutoHiddenState = explicitlyControlsOutline &&
            outlineAutoHiddenWindowIDs.contains(windowID)
        let recordsEmptyWindowIntent = explicitlyControlsOutline &&
            windowWorkspaces[index].outlineVisibilityWhileEmpty != isVisible
        guard windowWorkspaces[index].isRightSidebarVisible != isVisible ||
              clearsAutoHiddenState || recordsEmptyWindowIntent else { return }
        windowWorkspaces[index].openedNavigatorForSearch = nil
        windowWorkspaces[index].isRightSidebarVisible = isVisible
        // An explicit toggle while the window is empty hands visibility back to
        // the user; the auto-collapse must not restore the pane on first open.
        if explicitlyControlsOutline {
            outlineAutoHiddenWindowIDs.remove(windowID)
            windowWorkspaces[index].outlineVisibilityWhileEmpty = isVisible
        }
        notifyChange(.sidebarVisibility, windowIDs: [windowID])
    }

    func setRightSidebarMode(_ mode: RightSidebarMode, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        guard windowWorkspaces[index].rightSidebarMode != mode else { return }
        if mode == .search {
            windowWorkspaces[index].navigatorBeforeSearch = windowWorkspaces[index].rightSidebarMode
        }
        windowWorkspaces[index].openedNavigatorForSearch = nil
        windowWorkspaces[index].rightSidebarMode = mode
        notifyChange(.rightSidebarMode, windowIDs: [windowID])
    }

    func toggleRightSidebarMode(in windowID: UUID) {
        let nextMode = rightSidebarMode(in: windowID).toggledPreviewMode()
        setRightSidebarMode(nextMode, in: windowID)
    }

    func updateSearch(
        query: String,
        scope: SearchScope,
        options: SearchOptions = .default,
        in windowID: UUID
    ) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let startsSearch = windowWorkspaces[index].searchQuery.isEmpty && !trimmed.isEmpty
        let wasVisible = windowWorkspaces[index].isRightSidebarVisible
        windowWorkspaces[index].searchScope = scope
        windowWorkspaces[index].searchQuery = trimmed
        searchOptionsByWindowID[windowID] = options

        if trimmed.isEmpty {
            cancelSearchOperation(in: windowID)
            let previousTargetIDs = Set(searchSnapshots[windowID]?.source.targets.map(\.sessionID) ?? [])
            searchSnapshots.removeValue(forKey: windowID)
            windowWorkspaces[index].endSearchNavigation()
            clearUnusedSearchCaches(for: previousTargetIDs)
            prunePDFDocumentCache()
        } else {
            if startsSearch {
                let previous = windowWorkspaces[index].rightSidebarMode
                if previous != .search { windowWorkspaces[index].navigatorBeforeSearch = previous }
                windowWorkspaces[index].rightSidebarMode = .search
                if !wasVisible, !windowWorkspaces[index].sessionIDs.isEmpty {
                    windowWorkspaces[index].openedNavigatorForSearch = true
                    windowWorkspaces[index].isRightSidebarVisible = true
                }
            }
            rebuildSearchIfNeeded(in: windowID)
        }
        var change: DocumentStoreChange = [.search, .rightSidebarMode]
        if wasVisible != windowWorkspaces[index].isRightSidebarVisible { change.insert(.sidebarVisibility) }
        notifyChange(change, windowIDs: [windowID])
    }

    func clearSearch(in windowID: UUID) {
        updateSearch(
            query: "",
            scope: searchScope(in: windowID),
            options: searchOptions(in: windowID),
            in: windowID
        )
    }

    func searchSnapshot(in windowID: UUID) -> SearchSnapshot {
        searchSnapshots[windowID] ?? SearchSnapshot.empty(
            query: searchQuery(in: windowID),
            scope: searchScope(in: windowID),
            options: searchOptions(in: windowID)
        )
    }

    func searchSelection(for match: SearchSidebarMatch) -> PDFSelection? {
        guard case .page(let pageIndex) = match.location else { return nil }
        return searchSelection(
            pageIndex: pageIndex,
            textRange: match.textRange,
            sessionID: match.sessionID
        )
    }

    func searchMatches(for sessionID: UUID, in windowID: UUID) -> [DocumentSearchMatch] {
        let snapshot = searchSnapshot(in: windowID)
        if snapshot.scope == .allOpen, let tabID = publicSessionID(forDisplayedSessionID: sessionID, in: windowID) {
            return snapshot.matches(for: tabID)
        }
        return snapshot.matches(for: sessionID)
    }

    func searchSelections(for sessionID: UUID, in windowID: UUID) -> [PDFSelection] {
        searchMatches(for: sessionID, in: windowID)
            .prefix(Self.highlightedSearchSelectionLimit)
            .compactMap { match in
                guard case .page(let pageIndex) = match.location else { return nil }
                return searchSelection(pageIndex: pageIndex, textRange: match.textRange, sessionID: sessionID)
            }
    }

    func searchSelection(
        pageIndex: Int,
        textRange: NSRange,
        sessionID: UUID
    ) -> PDFSelection? {
        guard let document = try? pdfDocument(for: sessionID),
              let page = document.page(at: pageIndex) else { return nil }
        return page.selection(for: textRange)
    }

    func selectHighlightColor(at index: Int) {
        guard appConfiguration.annotations.highlights.colors.indices.contains(index) else { return }
        var updated = appConfiguration
        updated.annotations.highlights.selectedIndex = index
        updateAppConfiguration(updated)
    }

    func updateAppConfiguration(_ configuration: AppConfiguration) {
        guard appConfiguration != configuration else { return }
        if configuration.onlyChangesHighlights(from: appConfiguration) {
            appConfiguration = configuration
            NotificationCenter.default.post(name: .highlightPreferencesDidChange, object: self)
            return
        }
        let previousFitWidthOnOpen = appConfiguration.reader.fitWidthOnOpen
        let autoLockChanged = appConfiguration.reader.autoLockAfterFitTextWidth
            != configuration.reader.autoLockAfterFitTextWidth
        let layoutWidthsChanged = appConfiguration.layout.leftSidebarWidth != configuration.layout.leftSidebarWidth ||
            appConfiguration.layout.rightSidebarWidth != configuration.layout.rightSidebarWidth
        appConfiguration = configuration

        let fitWidthChanged = previousFitWidthOnOpen != configuration.reader.fitWidthOnOpen
        let targetScaleMode: ReaderScaleMode = configuration.reader.fitWidthOnOpen ? .fitWidth : .manual

        if layoutWidthsChanged {
            for index in windowWorkspaces.indices {
                windowWorkspaces[index].leftSidebarWidth = configuration.layout.leftSidebarWidth
                windowWorkspaces[index].rightSidebarWidth = configuration.layout.rightSidebarWidth
            }
        }

        for index in sessions.indices {
            guard !sessions[index].isEPUB else { continue }
            sessions[index].annotationSavePolicy = configuration.annotations.autoSavePolicy
            let wasTextFit = sessions[index].scaleMode == .fitTextWidth
            if fitWidthChanged, sessions[index].scaleMode != targetScaleMode {
                sessions[index].scaleMode = targetScaleMode
            }
            if autoLockChanged, wasTextFit {
                sessions[index].isHorizontalPanLocked = configuration.reader.autoLockAfterFitTextWidth
                    && sessions[index].scaleMode == .fitTextWidth
                    && !sessions[index].isBlank && !sessions[index].displayMode.usesBookLayout
            } else if wasTextFit, sessions[index].scaleMode != .fitTextWidth,
                      configuration.reader.autoLockAfterFitTextWidth {
                sessions[index].isHorizontalPanLocked = false
            }
            if fitWidthChanged || autoLockChanged && wasTextFit {
                persistReadingState(for: sessions[index])
            }
        }

        notifyChange(.appearance)
    }

    func invalidateCleanSessionAfterExternalChange(at sessionIndex: Array<DocumentSession>.Index, snapshot: PDFFileSnapshot) {
        let sessionID = sessions[sessionIndex].id
        discardPDFDocumentCache(for: sessionID)
        sessions[sessionIndex].pageCount = nil
        sessions[sessionIndex].outlineTree = []
        sessions[sessionIndex].isOutlineLoaded = false
        sessions[sessionIndex].firstPagePosition = nil
        sessions[sessionIndex].fileSnapshot = snapshot
    }

    func clampReadingPositionIfNeeded(
        for sessionIndex: Array<DocumentSession>.Index,
        in document: PDFDocument
    ) {
        guard document.pageCount > 0 else { return }
        let session = sessions[sessionIndex]
        let clampedPageIndex = min(max(session.lastReadPosition.pageIndex, 0), document.pageCount - 1)
        let currentPageIndex = min(max(session.currentPageIndex, 0), document.pageCount - 1)
        let needsPageTop = session.needsInitialReadingPosition ||
            clampedPageIndex != session.lastReadPosition.pageIndex
        guard needsPageTop ||
                currentPageIndex != session.currentPageIndex else { return }

        sessions[sessionIndex].currentPageIndex = clampedPageIndex
        if needsPageTop {
            guard let page = document.page(at: clampedPageIndex) else { return }
            sessions[sessionIndex].lastReadPosition = ReadingPosition.pageTop(
                pageIndex: clampedPageIndex,
                pageBounds: page.bounds(for: .cropBox)
            )
        }
        sessions[sessionIndex].needsInitialReadingPosition = false
        persistReadingState(for: sessions[sessionIndex])
    }

    func touchPDFDocument(_ sessionID: UUID) {
        pdfDocumentRecency.removeAll { $0 == sessionID }
        pdfDocumentRecency.append(sessionID)
    }

    func discardPDFDocumentCache(for sessionID: UUID) {
        if let document = pdfDocumentCache.removeValue(forKey: sessionID) {
            mathPages.invalidate(document)
        }
        pdfDocumentRecency.removeAll { $0 == sessionID }
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].searchCache.clear()
        sessions[index].annotationCache.clear()
        sessions[index].isAnnotationCacheLoaded = false
        // Undo records refer to annotations in this exact PDFDocument instance.
        sessions[index].needsFullTextWrite = false
        sessions[index].undoStack.removeAll()
        sessions[index].redoStack.removeAll()
    }

    func pinnedPDFDocumentIDs() -> Set<UUID> {
        var pinned = Set(sessions.filter(\.isDirty).map(\.id))
        for window in windowWorkspaces {
            for sessionID in window.activeGroup?.sessionIDs ?? [] {
                pinned.insert(documentSessionID(for: sessionID))
            }
        }
        return pinned
    }

    func prunePDFDocumentCache() {
        let pinned = pinnedPDFDocumentIDs()
        while pdfDocumentCache.count > Self.livePDFDocumentLimit {
            guard let victim = pdfDocumentRecency.first(where: { pinned.contains($0) == false }) else { return }
            discardPDFDocumentCache(for: victim)
        }
    }

    func cancelSearchOperation(in windowID: UUID) {
        searchOperations.removeValue(forKey: windowID)?.cancel()
    }

    func rebuildSearchIfNeeded(in windowID: UUID) {
        guard let workspace = windowWorkspace(for: windowID) else {
            cancelSearchOperation(in: windowID)
            searchSnapshots.removeValue(forKey: windowID)
            return
        }
        let query = workspace.searchQuery
        guard query.isEmpty == false else {
            cancelSearchOperation(in: windowID)
            searchSnapshots.removeValue(forKey: windowID)
            return
        }

        let source = SearchSnapshotSource(
            query: query,
            scope: workspace.searchScope,
            options: searchOptions(in: windowID),
            targets: searchTargetSessionIDs(in: workspace).compactMap { sessionID in
                guard let session = session(for: sessionID) else { return nil }
                return SearchSnapshotSource.Target(
                    sessionID: sessionID,
                    sessionTitle: session.title,
                    url: session.url,
                    fileSnapshot: session.fileSnapshot
                )
            }
        )
        guard searchSnapshots[windowID]?.source != source else { return }
        cancelSearchOperation(in: windowID)

        var cachedMatches: [UUID: [DocumentSearchMatch]] = [:]
        for target in source.targets {
            guard let session = session(for: target.sessionID),
                  session.searchCache.query == query,
                  session.searchCache.options == source.options else { continue }
            cachedMatches[target.sessionID] = session.searchCache.matches
        }

        let operation = DocumentSearchOperation(
            source: source,
            cachedMatchesBySessionID: cachedMatches,
            loadDocument: { [weak self] target in
                guard let self, self.session(for: target.sessionID)?.hasPageChanges == true else {
                    return PDFDocument(url: target.url)
                }
                // The on-disk order is stale until Save. Search a private snapshot
                // so PDFKit can cancel the query independently of the reader.
                return self.loadedPDFDocument(for: target.sessionID)?.dataRepresentation().flatMap(PDFDocument.init(data:))
            }
        )
        operation.onUpdate = { [weak self, weak operation] matchesBySessionID, isSearching in
            guard let self,
                  let operation,
                  self.searchOperations[windowID] === operation else { return }
            for target in source.targets {
                guard let matches = matchesBySessionID[target.sessionID],
                      let index = self.sessions.firstIndex(where: { $0.id == target.sessionID }) else { continue }
                self.sessions[index].searchCache = DocumentSearchCache(
                    query: source.query,
                    options: source.options,
                    matches: matches
                )
            }
            self.searchSnapshots[windowID] = SearchSnapshot.make(
                source: source,
                matchesBySessionID: matchesBySessionID,
                isSearching: isSearching
            )
            self.notifyChange(.search, windowIDs: [windowID], persistState: false)
            if isSearching == false {
                self.searchOperations.removeValue(forKey: windowID)
            }
        }
        searchOperations[windowID] = operation
        searchSnapshots[windowID] = SearchSnapshot.make(
            source: source,
            matchesBySessionID: cachedMatches,
            isSearching: source.targets.count > cachedMatches.count
        )
        operation.start()
    }

    func searchTargetSessionIDs(in workspace: WindowWorkspace) -> [UUID] {
        switch workspace.searchScope {
        case .currentDocument:
            workspace.activeSessionID.map { [$0] } ?? []
        case .allOpen:
            workspace.sessionIDs
        }
    }

    func invalidateSearchSnapshots(referencing sessionIDs: Set<UUID>) {
        let invalidatedWindowIDs = searchSnapshots.compactMap { windowID, snapshot in
            snapshot.source.targets.contains { sessionIDs.contains($0.sessionID) } ? windowID : nil
        }
        for windowID in invalidatedWindowIDs {
            cancelSearchOperation(in: windowID)
            searchSnapshots.removeValue(forKey: windowID)
        }
    }

    func clearUnusedSearchCaches(for sessionIDs: Set<UUID>) {
        let referencedSessionIDs = Set(searchSnapshots.values.flatMap { snapshot in
            snapshot.source.targets.map(\.sessionID)
        })
        for index in sessions.indices
            where sessionIDs.contains(sessions[index].id)
                && referencedSessionIDs.contains(sessions[index].id) == false {
            sessions[index].searchCache.clear()
        }
    }

    func notifyChange(
        _ change: DocumentStoreChange = .all,
        windowIDs: Set<UUID>? = nil,
        sessionIDs: Set<UUID>? = nil,
        annotationPages: IndexSet? = nil,
        persistState: Bool? = nil
    ) {
        if change.contains(.content) || change.contains(.tabs) {
            if let windowIDs {
                for windowID in windowIDs {
                    outlineSnapshots.removeValue(forKey: windowID)
                }
            } else {
                outlineSnapshots.removeAll(keepingCapacity: true)
            }
        }
        // Reading changes already saved the session snapshot; annotation bytes live in the PDF.
        let shouldPersist = persistState
            ?? change.containsOnly([.readingPosition, .annotations]) == false
        if shouldPersist {
            persistDocumentStoreState()
        }
        var userInfo: [String: Any] = [DocumentStoreChange.notificationUserInfoKey: change.rawValue]
        if let windowIDs {
            userInfo[DocumentStoreChange.windowIDsUserInfoKey] = windowIDs
        }
        if let annotationPages {
            userInfo[DocumentStoreChange.annotationPagesUserInfoKey] = annotationPages
        }
        if let sessionIDs {
            let comparisonIDs = change.contains(.annotations) ? sharedDocumentSources.compactMap { comparisonID, sourceID in
                sessionIDs.contains(sourceID) ? comparisonID : nil
            } : []
            userInfo[DocumentStoreChange.sessionIDsUserInfoKey] = sessionIDs.union(comparisonIDs)
        }
        NotificationCenter.default.post(
            name: .documentStoreDidChange,
            object: self,
            userInfo: userInfo
        )
    }

    var defaultScaleMode: ReaderScaleMode {
        appConfiguration.reader.fitWidthOnOpen ? .fitWidth : .manual
    }

    func resolvedScaleMode(_ restoredScaleMode: ReaderScaleMode?) -> ReaderScaleMode {
        guard let restoredScaleMode else { return defaultScaleMode }
        guard restoredScaleMode == .fitWidth else { return restoredScaleMode }
        return appConfiguration.reader.fitWidthOnOpen ? .fitWidth : .manual
    }

    func makeSession(
        documentAt url: URL,
        seedState: DocumentSession? = nil
    ) throws -> DocumentSession {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw DocumentStoreError.unreadableDocument(url)
        }

        let restoredState = seedState == nil ? try readingStateStore.loadState(for: url) : nil
        let lastReadPosition = seedState.map {
            $0.needsInitialReadingPosition ? nil : $0.lastReadPosition
        } ?? restoredState?.readingPosition.pdfPosition
        return DocumentSession(
            url: url,
            title: seedState?.title,
            pageCount: seedState?.pageCount,
            currentPageIndex: seedState?.currentPageIndex ?? restoredState?.readingPosition.pdfPosition?.pageIndex ?? 0,
            displayMode: seedState?.displayMode ?? restoredState?.displayMode ?? appConfiguration.reader.defaultDisplayMode,
            scaleMode: seedState?.scaleMode ?? resolvedScaleMode(restoredState?.scaleMode),
            zoomScale: seedState?.zoomScale ?? restoredState?.scaleFactor ?? 1.0,
            overviewPageWidth: seedState?.overviewPageWidth ?? restoredState?.overviewPageWidth,
            isHorizontalPanLocked: seedState?.isHorizontalPanLocked ?? restoredState?.isHorizontalPanLocked ?? false,
            lastReadPosition: lastReadPosition,
            epubPosition: seedState?.epubPosition ?? restoredState?.readingPosition.epubPosition,
            outlineTree: [],
            isOutlineLoaded: false,
            annotationSavePolicy: seedState?.annotationSavePolicy ?? appConfiguration.annotations.autoSavePolicy,
            annotationCache: seedState?.annotationCache ?? DocumentHighlightCache(),
            isAnnotationCacheLoaded: seedState?.isAnnotationCacheLoaded ?? false
        )
    }

    func duplicateSessionForSplitComparison(from sessionID: UUID, tabSessionID: UUID) -> UUID? {
        guard let source = session(for: sessionID), !source.isBlank else { return nil }
        var duplicate = DocumentSession(
            url: source.url, title: source.title, pageCount: source.pageCount,
            currentPageIndex: source.currentPageIndex, displayMode: source.displayMode,
            scaleMode: source.scaleMode, zoomScale: source.zoomScale,
            overviewPageWidth: source.overviewPageWidth,
            isHorizontalPanLocked: source.isHorizontalPanLocked,
            lastReadPosition: source.needsInitialReadingPosition ? nil : source.lastReadPosition,
            epubPosition: source.epubPosition,
            annotationSavePolicy: source.annotationSavePolicy, fileSnapshot: source.fileSnapshot)
        duplicate.tabSessionID = tabSessionID
        sessions.append(duplicate)
        sharedDocumentSources[duplicate.id] = documentSessionID(for: sessionID)
        return duplicate.id
    }

    func copyReadingState(from source: DocumentSession, to sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].currentPageIndex = source.currentPageIndex
        sessions[index].displayMode = source.displayMode
        sessions[index].scaleMode = source.scaleMode
        sessions[index].zoomScale = source.zoomScale
        sessions[index].overviewPageWidth = source.overviewPageWidth
        sessions[index].isHorizontalPanLocked = source.isHorizontalPanLocked
        sessions[index].lastReadPosition = source.lastReadPosition
        if let position = source.epubPosition { sessions[index].epub?.position = position }
        sessions[index].needsInitialReadingPosition = source.needsInitialReadingPosition
    }

    func renameSession(_ title: String, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard sessions[index].isBlank == false else {
            sessions[index].title = title
            notifyChange(.tabs, sessionIDs: [sessionID])
            return
        }
        guard title.isEmpty == false, title.contains("/") == false else { return }
        let oldURL = sessions[index].url
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(title).appendingPathExtension(oldURL.pathExtension)

        guard oldURL != newURL else {
            sessions[index].title = title
            notifyChange(.tabs, sessionIDs: [sessionID])
            return
        }

        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
        } catch {
            NSLog("Serein failed to rename file: %@", error.localizedDescription)
            return
        }

        let snapshot = sessions[index].isPDF ? PDFFileSnapshot(url: newURL) : nil
        let affectedIndexes = sessions.indices.filter { sessions[$0].url == oldURL }
        let affectedSessionIDs = Set(affectedIndexes.map { sessions[$0].id })
        for affectedIndex in affectedIndexes {
            sessions[affectedIndex].url = newURL
            sessions[affectedIndex].title = title
            sessions[affectedIndex].fileSnapshot = snapshot
            sessions[affectedIndex].annotationGeneration &+= 1
        }
        syncPDFFileMonitor()

        if let oldState = try? readingStateStore.loadState(for: oldURL) {
            var migratedState = oldState
            migratedState.url = newURL
            try? readingStateStore.saveState(migratedState)
        }

        recentDocumentURLs = (try? recentFilesStore.replaceURL(oldURL, with: newURL)) ?? recentDocumentURLs
        noteRecentDocumentURL?(newURL)

        for windowIndex in windowWorkspaces.indices {
            for closedIndex in windowWorkspaces[windowIndex].recentlyClosedURLs.indices
            where windowWorkspaces[windowIndex].recentlyClosedURLs[closedIndex] == oldURL {
                windowWorkspaces[windowIndex].recentlyClosedURLs[closedIndex] = newURL
            }
        }

        invalidateSearchSnapshots(referencing: affectedSessionIDs)
        for workspace in windowWorkspaces {
            rebuildSearchIfNeeded(in: workspace.id)
        }
        notifyChange([.content, .tabs, .recentFiles], sessionIDs: affectedSessionIDs)
    }

    func updateSidebarWidths(left leftWidth: CGFloat, right rightWidth: CGFloat, in windowID: UUID) {
        guard let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }) else { return }
        let needsUpdate =
            windowWorkspaces[index].leftSidebarWidth != leftWidth ||
            windowWorkspaces[index].rightSidebarWidth != rightWidth
        guard needsUpdate else { return }

        windowWorkspaces[index].leftSidebarWidth = leftWidth
        windowWorkspaces[index].rightSidebarWidth = rightWidth
        persistDocumentStoreState()
    }

    func updateWindowFrame(_ frame: WindowFrame, in windowID: UUID) {
        guard frame.isValid,
              let index = windowWorkspaces.firstIndex(where: { $0.id == windowID }),
              windowWorkspaces[index].windowFrame != frame else { return }

        windowWorkspaces[index].windowFrame = frame
        persistDocumentStoreState()
    }

}
