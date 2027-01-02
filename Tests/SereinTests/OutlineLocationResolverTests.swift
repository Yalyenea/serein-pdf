import Foundation
import Testing
@testable import Serein

struct OutlineLocationResolverTests {
    @Test
    func samePageHeadingsBecomeCurrentOnlyAfterCrossingViewportTop() {
        let resolver = OutlineLocationResolver(nodes: [
            heading("Introduction", page: 0, y: 700),
            heading("Methods", page: 0, y: 400),
            heading("Results", page: 1, y: 700),
        ])
        #expect(activePath(resolver, page: 0, y: 720) == nil)
        #expect(activePath(resolver, page: 0, y: 700) == [0])
        #expect(activePath(resolver, page: 0, y: 401) == [0])
        #expect(activePath(resolver, page: 0, y: 400) == [1])
        #expect(activePath(resolver, page: 1, y: 720) == [1])
        #expect(activePath(resolver, page: 1, y: 690) == [2])
        #expect(activePath(resolver, page: 0, y: 600) == [0])
    }

    @Test
    func deepestHeadingWinsSharedDestinationButLaterSectionEndsThatChapter() {
        let resolver = OutlineLocationResolver(nodes: [
            heading("Chapter", page: 0, y: 700, children: [
                heading("Section", page: 0, y: 700, children: [
                    heading("Detail", page: 0, y: 500),
                ]),
            ]),
            heading("Next chapter", page: 0, y: 200),
        ])
        #expect(activePath(resolver, page: 0, y: 700) == [0, 0])
        #expect(activePath(resolver, page: 0, y: 450) == [0, 0, 0])
        #expect(activePath(resolver, page: 0, y: 100) == [1])
    }

    @Test
    func focusedComparisonMatchesSourceAndIgnoresOtherDocuments() {
        let sourceID = UUID()
        let comparisonID = UUID()
        let otherID = UUID()
        let resolver = OutlineLocationResolver(nodes: [
            heading("Source", page: 0, y: 700, sourceID: sourceID),
            heading("Other", page: 0, y: 300, sourceID: otherID),
            OutlineNode(title: "No destination", destination: nil, children: []),
        ])
        let position = ReadingPosition(pageIndex: 0, point: CGPoint(x: 0, y: 100))
        func active(_ session: UUID, source: UUID? = nil) -> Int? {
            resolver.activeEntryIndex(at: .init(
                sessionID: session, sourceSessionID: source ?? session, position: .pdf(position)
            ))
        }
        #expect(active(comparisonID, source: sourceID) == 0)
        #expect(active(otherID) == 1)
        #expect(active(UUID()) == nil)
    }

    @Test
    func epubFollowsTextOffsetsWithinTheVisibleChapterOnly() {
        func section(_ chapter: Int, _ fragment: String?, children: [OutlineNode] = []) -> OutlineNode {
            OutlineNode(title: fragment ?? "Chapter", destination: .epub(.init(chapter: chapter, fragment: fragment)),
                        children: children)
        }
        let resolver = OutlineLocationResolver(nodes: [
            section(0, nil),
            section(1, nil, children: [section(1, "details"), section(1, "missing"), section(1, "notes")]),
            section(2, "details"),
        ])
        func active(_ chapter: Int, _ offset: Int) -> [Int]? {
            let location = OutlineReadingLocation(
                sessionID: UUID(), sourceSessionID: UUID(),
                position: .epub(.init(chapter: chapter, offset: offset)), anchors: ["details": 12, "notes": 72]
            )
            return resolver.activeEntryIndex(at: location).map { resolver.entries[$0].path }
        }
        #expect(active(1, 11) == [1])
        #expect(active(1, 12) == [1, 0])
        #expect(active(1, 72) == [1, 2])
        #expect(active(2, 11) == [1, 2])
        #expect(active(2, 12) == [2])
        #expect(active(0, 12) == [0])
    }

    private func activePath(_ resolver: OutlineLocationResolver, page: Int, y: CGFloat) -> [Int]? {
        resolver.activeEntryIndex(at: .init(
            sessionID: UUID(), sourceSessionID: UUID(),
            position: .pdf(ReadingPosition(pageIndex: page, point: CGPoint(x: 0, y: y)))
        )).map { resolver.entries[$0].path }
    }

    private func heading(
        _ title: String,
        page: Int,
        y: CGFloat,
        sourceID: UUID? = nil,
        children: [OutlineNode] = []
    ) -> OutlineNode {
        OutlineNode(
            title: title,
            destination: .pdf(ReadingPosition(pageIndex: page, point: CGPoint(x: 0, y: y))),
            children: children,
            sourceSessionID: sourceID
        )
    }
}
