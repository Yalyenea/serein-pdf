import Foundation

struct EPUBDestination: Hashable, Sendable {
    let chapter: Int
    let fragment: String?
}

enum OutlineDestination: Hashable, Sendable {
    case pdf(ReadingPosition)
    case epub(EPUBDestination)
}

struct OutlineNavigationRequest: Equatable, Sendable {
    let sessionID: UUID
    let destination: OutlineDestination
}

struct OutlineNode: Hashable, Sendable {
    var title: String
    var destination: OutlineDestination?
    var children: [OutlineNode]
    var sourceSessionID: UUID?
    var isDocumentRoot = false

    var pageIndex: Int? {
        guard case let .pdf(position) = destination else { return nil }
        return position.pageIndex
    }

    var destinationPoint: CGPoint? {
        guard case let .pdf(position) = destination else { return nil }
        return position.point
    }

    var epubDestination: EPUBDestination? {
        guard case let .epub(target) = destination else { return nil }
        return target
    }
}

extension Array where Element == OutlineNode {
    func withSourceSessionID(_ sessionID: UUID) -> [OutlineNode] {
        map { node in
            var copy = node
            copy.sourceSessionID = sessionID
            copy.children = node.children.withSourceSessionID(sessionID)
            return copy
        }
    }
}
