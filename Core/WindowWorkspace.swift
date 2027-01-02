import Foundation

enum NavigatorPosition: String, Codable, CaseIterable, Sendable {
    case left, right

    var opposite: Self { self == .left ? .right : .left }
}

enum RightSidebarMode: Int, CaseIterable, Codable, Sendable {
    case outline = 0
    case pages = 1
    case search = 2
    case annotations = 3

    func supports(_ session: DocumentSession) -> Bool {
        switch self {
        case .outline, .search: true
        case .pages, .annotations: !session.isEPUB
        }
    }

    func toggledPreviewMode() -> RightSidebarMode {
        switch self {
        case .outline:
            .pages
        case .pages:
            .outline
        case .search:
            .pages
        case .annotations:
            .pages
        }
    }
}

enum SearchScope: String, CaseIterable, Codable, Sendable {
    case currentDocument = "current_document"
    case allOpen = "all_open"

    var placeholder: String {
        switch self {
        case .currentDocument:
            L10n.text("Find in document", "在当前文档中查找")
        case .allOpen:
            L10n.text("Find in all open documents", "在所有打开的文档中查找")
        }
    }
}

struct ContinuousReadingState: Equatable, Codable, Sendable {
    var orderedSessionIDs: [UUID]

    init(orderedSessionIDs: [UUID] = []) {
        self.orderedSessionIDs = orderedSessionIDs
    }

    var isEnabled: Bool {
        orderedSessionIDs.count > 1
    }
}

struct ContinuousReadingTarget: Equatable, Sendable {
    var sessionID: UUID
    var readingPosition: ReadingPosition
}

struct ReaderSplitPair: Equatable, Sendable {
    var primarySessionID: UUID
    var secondarySessionID: UUID
}

struct WindowFrame: Equatable, Codable, Sendable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }

    var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    func cascaded(dx: CGFloat = 24, dy: CGFloat = -24) -> WindowFrame {
        WindowFrame(x: x + dx, y: y + dy, width: width, height: height)
    }
}

struct WindowWorkspace: Equatable, Codable, Sendable {
    let id: UUID
    var sessionIDs: [UUID] = []
    var selectedSessionIDs: Set<UUID> = []
    var continuousReadingState = ContinuousReadingState()
    var groups: [ReaderLayoutGroup] = []
    var activeGroupID: UUID?
    var recentlyClosedURLs: [URL] = []
    var searchQuery = ""
    var searchScope: SearchScope = .currentDocument

    var documentMRU: [UUID] = []
    var tabPresentationMode: TabPresentationMode
    var navigatorPosition: NavigatorPosition?
    var stacksSidebars: Bool?
    var stackedTabsFraction: CGFloat?
    // The stored left/right fields always refer to documents/navigation respectively.
    var isLeftSidebarVisible: Bool
    var isRightSidebarVisible: Bool
    var rightSidebarMode: RightSidebarMode
    var navigatorBeforeSearch: RightSidebarMode?
    var openedNavigatorForSearch: Bool?

    mutating func endSearchNavigation() {
        if rightSidebarMode == .search {
            rightSidebarMode = navigatorBeforeSearch ?? .outline
        }
        if openedNavigatorForSearch == true { isRightSidebarVisible = false }
        navigatorBeforeSearch = nil
        openedNavigatorForSearch = nil
    }

    var leftSidebarWidth: CGFloat?
    var rightSidebarWidth: CGFloat?
    var windowFrame: WindowFrame?
    /// Preserve an explicit sidebar choice made before the first document opens.
    var outlineVisibilityWhileEmpty: Bool?

    init(
        id: UUID = UUID(),
        sessionIDs: [UUID] = [],
        selectedSessionIDs: Set<UUID> = [],
        continuousReadingState: ContinuousReadingState = ContinuousReadingState(),
        tabPresentationMode: TabPresentationMode = .verticalSidebar,
        isLeftSidebarVisible: Bool = true,
        isRightSidebarVisible: Bool = true,
        rightSidebarMode: RightSidebarMode = .outline,
        searchQuery: String = "",
        searchScope: SearchScope = .currentDocument,
        isSplitEnabled: Bool = false,
        splitLayout: ReaderSplitLayout = .sideBySide,
        primarySessionID: UUID? = nil,
        secondarySessionID: UUID? = nil,
        focusedPane: ReaderPane = .primary,
        recentlyClosedURLs: [URL] = [],
        leftSidebarWidth: CGFloat? = nil,
        rightSidebarWidth: CGFloat? = nil,
        windowFrame: WindowFrame? = nil
    ) {
        self.id = id
        self.sessionIDs = sessionIDs
        self.selectedSessionIDs = selectedSessionIDs
        self.continuousReadingState = continuousReadingState
        self.searchQuery = searchQuery
        self.searchScope = searchScope
        self.recentlyClosedURLs = recentlyClosedURLs
        self.tabPresentationMode = tabPresentationMode
        self.isLeftSidebarVisible = isLeftSidebarVisible
        self.isRightSidebarVisible = isRightSidebarVisible
        self.rightSidebarMode = rightSidebarMode
        self.leftSidebarWidth = leftSidebarWidth
        self.rightSidebarWidth = rightSidebarWidth
        self.windowFrame = windowFrame
        if let primarySessionID {
            var group = ReaderLayoutGroup(sessionID: primarySessionID)
            if isSplitEnabled {
                group.root = .split(id: UUID(), layout: splitLayout, ratio: 0.5,
                                    first: .pane(.primary), second: .pane(.secondary))
                group.sessionIDsByPane[.secondary] = secondarySessionID
                group.focusedPane = focusedPane
            }
            self.activeGroup = group
        }
    }

    var activeGroup: ReaderLayoutGroup? {
        get { groups.first { $0.id == activeGroupID } }
        set {
            guard let newValue else { activeGroupID = nil; return }
            if let index = groups.firstIndex(where: { $0.id == newValue.id }) {
                groups.remove(at: index)
            }
            groups.append(newValue)
            activeGroupID = newValue.id
        }
    }

    var referencedSessionIDs: Set<UUID> {
        Set(sessionIDs + groups.flatMap(\.sessionIDs))
    }

    var readerLayout: ReaderLayoutNode? { activeGroup?.root }
    var paneIDs: [ReaderPane] { readerLayout?.paneIDs ?? [] }
    var activeSessionID: UUID? { activeGroup?.sessionIDsByPane[focusedPane] }
    var focusedPane: ReaderPane {
        get { activeGroup?.focusedPane ?? .primary }
        set { activeGroup?.focusedPane = newValue }
    }
    var isSplitEnabled: Bool {
        get { paneIDs.count > 1 }
        set {
            guard newValue != isSplitEnabled else { return }
            guard var group = activeGroup else { return }
            if newValue {
                let addedPane: ReaderPane = group.root.paneIDs.contains(.secondary) ? ReaderPane() : .secondary
                group.root = .split(id: UUID(), layout: .sideBySide, ratio: 0.5,
                                    first: group.root, second: .pane(addedPane))
            } else {
                let retained = group.sessionIDsByPane[group.focusedPane]
                group.root = .pane(.primary)
                group.sessionIDsByPane = retained.map { [.primary: $0] } ?? [:]
                group.focusedPane = .primary
                group.zoomedPane = nil
            }
            activeGroup = group
        }
    }
    var splitLayout: ReaderSplitLayout {
        get {
            if case let .split(_, layout, _, _, _) = readerLayout { return layout }
            return .sideBySide
        }
        set {
            guard var group = activeGroup,
                  case let .split(id, _, ratio, first, second) = group.root else { return }
            group.root = .split(id: id, layout: newValue, ratio: ratio, first: first, second: second)
            activeGroup = group
        }
    }
    var primarySessionID: UUID? {
        get { paneIDs.first.flatMap { activeGroup?.sessionIDsByPane[$0] } }
        set {
            if activeGroup == nil, let newValue {
                activeGroup = ReaderLayoutGroup(sessionID: newValue)
            } else if let first = paneIDs.first {
                activeGroup?.sessionIDsByPane[first] = newValue
            }
        }
    }
    var secondarySessionID: UUID? {
        get {
            guard paneIDs.count > 1 else { return nil }
            return activeGroup?.sessionIDsByPane[paneIDs[1]]
        }
        set {
            guard paneIDs.count > 1 else { return }
            let second = paneIDs[1]
            activeGroup?.sessionIDsByPane[second] = newValue
        }
    }
    var splitPair: ReaderSplitPair? {
        get {
            guard let group = groups.first(where: { $0.root.paneIDs.count > 1 }),
                  group.sessionIDs.count >= 2 else { return nil }
            return ReaderSplitPair(primarySessionID: group.sessionIDs[0], secondarySessionID: group.sessionIDs[1])
        }
    }
}
