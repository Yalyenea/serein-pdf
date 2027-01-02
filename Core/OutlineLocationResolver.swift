import Foundation

/// An outline index reused while the viewport moves.
struct OutlineLocationResolver {
    struct Entry {
        let node: OutlineNode
        let path: [Int]

        var level: Int { path.count - 1 }
    }

    let entries: [Entry]

    init(nodes: [OutlineNode]) {
        var entries: [Entry] = []
        func append(_ nodes: [OutlineNode], prefix: [Int]) {
            for (index, node) in nodes.enumerated() {
                let path = prefix + [index]
                entries.append(Entry(node: node, path: path))
                append(node.children, prefix: path)
            }
        }
        append(nodes, prefix: [])
        self.entries = entries
    }

    func activeEntryIndex(at location: OutlineReadingLocation) -> Int? {
        switch location.position {
        case let .pdf(position):
            return nearestHeading(at: location) { node, _ -> (Int, CGFloat)? in
                guard let page = node.pageIndex, let point = node.destinationPoint,
                      page < position.pageIndex || (page == position.pageIndex && point.y >= position.pointY)
                else { return nil }
                return (page, -point.y) // PDF coordinates increase upward.
            }
        case let .epub(position):
            return nearestHeading(at: location) { node, index -> (Int, Int)? in
                guard let target = node.epubDestination, target.chapter <= position.chapter else { return nil }
                // Only the current chapter's anchors are resident. Earlier sections follow TOC order.
                if target.chapter < position.chapter { return (target.chapter, index) }
                guard let fragment = target.fragment else { return (target.chapter, 0) }
                guard let start = location.anchors[fragment], start <= position.offset else { return nil }
                return (target.chapter, start)
            }
        }
    }

    private func nearestHeading<Offset: Comparable>(
        at location: OutlineReadingLocation,
        position: (OutlineNode, Int) -> (Int, Offset)?
    ) -> Int? {
        var best: (index: Int, rank: (Int, Offset, Int))?
        for (index, entry) in entries.enumerated() {
            if let sourceID = entry.node.sourceSessionID, !location.matches(sourceID) {
                continue
            }
            guard let (section, offset) = position(entry.node, index) else { continue }
            let rank = (section, offset, entry.level)
            if let best, rank <= best.rank { continue }
            best = (index, rank)
        }
        return best?.index
    }
}

struct OutlineReadingLocation: Equatable {
    let sessionID: UUID
    let sourceSessionID: UUID
    let position: ReadingLocation
    var anchors: [String: Int] = [:]

    func matches(_ id: UUID) -> Bool { sessionID == id || sourceSessionID == id }

    @MainActor
    static func capture(from store: DocumentStore, windowID: UUID) -> OutlineReadingLocation? {
        guard let session = store.activeSession(in: windowID) else { return nil }
        return OutlineReadingLocation(
            sessionID: session.id,
            sourceSessionID: store.publicSessionID(forDisplayedSessionID: session.id, in: windowID) ?? session.id,
            position: session.readingLocation,
            anchors: session.epubAnchors
        )
    }

    @MainActor
    static func fromViewportNotification(
        _ notification: Notification,
        documentStore: DocumentStore,
        windowID: UUID
    ) -> OutlineReadingLocation? {
        guard let sessionID = notification.userInfo?["sessionID"] as? UUID,
              let position = notification.userInfo?["position"] as? ReadingPosition,
              let location = capture(from: documentStore, windowID: windowID),
              location.sessionID == sessionID, case .pdf = location.position else { return nil }
        return OutlineReadingLocation(
            sessionID: sessionID,
            sourceSessionID: location.sourceSessionID,
            position: .pdf(position)
        )
    }
}
