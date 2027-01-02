import Foundation
import SereinEPUB

struct EPUBPosition: Codable, Equatable, Sendable {
    let chapter: Int
    /// UTF-16 offset in the normalized chapter, independent of font and pane width.
    let offset: Int

    static let start = EPUBPosition(chapter: 0, offset: 0)
}

final class EPUBReadingSession {
    var position: EPUBPosition
    var pendingScrollPosition: (@MainActor () -> EPUBPosition?)?
    var anchors: [String: Int] = [:]
    weak var publication: EPUBPublication?

    init(position: EPUBPosition) {
        self.position = position
    }
}

/// Visible panes own the publication. The last pane going away releases the
/// archive, its descriptor and the last in-flight read without a cache eviction pass.
@MainActor
final class EPUBPublication {
    let open: Task<EPUBBook, Error>
    private weak var lastChapter: Chapter?

    init(url: URL) {
        open = Task.detached(priority: .userInitiated) { try EPUBBook(url: url) }
    }

    deinit { open.cancel() }

    final class Chapter {
        let index: Int
        let load: Task<EPUBChapter, Error>

        init(_ index: Int, book: EPUBBook) {
            self.index = index
            load = Task.detached(priority: .userInitiated) { try book.chapter(at: index) }
        }

        deinit { load.cancel() }
    }

    func chapter(_ index: Int, in book: EPUBBook) -> Chapter {
        if let lastChapter, lastChapter.index == index { return lastChapter }
        let chapter = Chapter(index, book: book)
        lastChapter = chapter
        return chapter
    }
}

extension DocumentStore {
    func publication(for session: DocumentSession) -> EPUBPublication {
        let owner = self.session(for: documentSessionID(for: session.id))?.epub
        if let publication = owner?.publication { return publication }
        let publication = EPUBPublication(url: session.url)
        owner?.publication = publication
        return publication
    }

    func setEPUBOutline(_ book: EPUBBook, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), sessions[index].isEPUB else { return }
        func node(_ entry: EPUBOutline) -> OutlineNode {
            let destination = entry.target.flatMap { target in
                book.index(of: target.path).map { EPUBDestination(chapter: $0, fragment: target.fragment) }
            }
            return OutlineNode(title: entry.title, destination: destination.map(OutlineDestination.epub),
                               children: entry.children.map(node), sourceSessionID: sessionID)
        }
        let nodes = book.contents.map(node)
        guard sessions[index].outlineTree != nodes else { return }
        sessions[index].outlineTree = nodes
        sessions[index].isOutlineLoaded = true
        notifyChange(.content, sessionIDs: [sessionID], persistState: false)
    }

    func updateEPUBPosition(_ position: EPUBPosition, scaleFactor: CGFloat, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let epub = sessions[index].epub,
              epub.position != position || sessions[index].zoomScale != scaleFactor else { return }
        epub.position = position
        sessions[index].zoomScale = scaleFactor
        persistReadingState(for: sessions[index])
        notifyChange(.readingPosition, sessionIDs: [sessionID])
    }
}
