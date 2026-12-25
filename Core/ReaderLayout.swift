import Foundation

struct ReaderPane: RawRepresentable, Hashable, Codable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init() { rawValue = UUID().uuidString }
    static let primary = ReaderPane(rawValue: "primary")
    static let secondary = ReaderPane(rawValue: "secondary")

    init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum ReaderSplitLayout: String, Equatable, Codable, Sendable {
    case sideBySide
    case stacked
}

enum ReaderSplitPlacement: Equatable, Sendable {
    case before
    case after
}

enum ReaderPaneDropZone: Equatable, Sendable {
    case left, right, top, bottom, center

    var splitLayout: ReaderSplitLayout? {
        switch self {
        case .left, .right: .sideBySide
        case .top, .bottom: .stacked
        case .center: nil
        }
    }

    var splitPlacement: ReaderSplitPlacement? {
        switch self {
        case .left, .top: .before
        case .right, .bottom: .after
        case .center: nil
        }
    }
}

indirect enum ReaderLayoutNode: Equatable, Codable, Sendable {
    case pane(ReaderPane)
    case split(id: UUID, layout: ReaderSplitLayout, ratio: Double, first: ReaderLayoutNode, second: ReaderLayoutNode)

    var paneIDs: [ReaderPane] {
        switch self {
        case let .pane(id): [id]
        case let .split(_, _, _, first, second): first.paneIDs + second.paneIDs
        }
    }

    func replacing(_ pane: ReaderPane, with replacement: ReaderLayoutNode) -> ReaderLayoutNode {
        switch self {
        case let .pane(id): id == pane ? replacement : self
        case let .split(id, layout, ratio, first, second):
            .split(id: id, layout: layout, ratio: ratio,
                   first: first.replacing(pane, with: replacement),
                   second: second.replacing(pane, with: replacement))
        }
    }

    func removing(_ pane: ReaderPane) -> ReaderLayoutNode? {
        switch self {
        case let .pane(id): return id == pane ? nil : self
        case let .split(id, layout, ratio, first, second):
            let left = first.removing(pane)
            let right = second.removing(pane)
            if let left, let right {
                return .split(id: id, layout: layout, ratio: ratio, first: left, second: right)
            }
            return left ?? right
        }
    }

    func updatingRatio(_ ratio: Double, splitID: UUID) -> ReaderLayoutNode {
        switch self {
        case .pane: self
        case let .split(id, layout, previousRatio, first, second):
            .split(id: id, layout: layout, ratio: id == splitID ? ratio : previousRatio,
                   first: first.updatingRatio(ratio, splitID: splitID),
                   second: second.updatingRatio(ratio, splitID: splitID))
        }
    }
}

struct ReaderPaneState: Equatable, Sendable {
    let id: ReaderPane
    let sessionID: UUID?
}

struct ReaderLayoutGroup: Equatable, Codable, Sendable {
    let id: UUID
    var root: ReaderLayoutNode
    var sessionIDsByPane: [ReaderPane: UUID]
    var focusedPane: ReaderPane
    var zoomedPane: ReaderPane?

    init(sessionID: UUID?, pane: ReaderPane = .primary) {
        id = UUID()
        root = .pane(pane)
        sessionIDsByPane = sessionID.map { [pane: $0] } ?? [:]
        focusedPane = pane
    }

    var sessionIDs: [UUID] { root.paneIDs.compactMap { sessionIDsByPane[$0] } }

    mutating func removePane(_ pane: ReaderPane) {
        guard let updated = root.removing(pane) else { return }
        root = updated
        sessionIDsByPane.removeValue(forKey: pane)
        if focusedPane == pane { focusedPane = root.paneIDs[0] }
        if zoomedPane == pane || root.paneIDs.count == 1 { zoomedPane = nil }
    }
}
