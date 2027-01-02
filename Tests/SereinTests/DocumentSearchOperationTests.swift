import Foundation
import PDFKit
import SereinEPUB
import XCTest
@testable import Serein

@MainActor
final class DocumentSearchOperationTests: XCTestCase {
    func testEPUBUsesChapterUTF16RangesAndOnlyAcceptedOccurrencesInPreview() throws {
        let url = try makeEPUB(chapters: [
            "<p>🍎 needles Needle, <em>needle</em>.</p>",
            "<p>序言 " + String(repeating: "🍎 needle ", count: 50) + "</p>"
        ])
        let book = try EPUBBook(url: url)
        let chapters = try book.paths.indices.map { try book.chapter(at: $0).text as NSString }
        let source = SearchSnapshotSource(
            query: "needle", scope: .currentDocument, options: SearchOptions(isCaseSensitive: true, matchesWholeWords: true),
            targets: [.init(sessionID: UUID(), sessionTitle: "Book", url: url, fileSnapshot: nil)]
        )
        let matches = EPUBSearch.matches(in: url, query: source.query, options: source.options)
        let snapshot = SearchSnapshot.make(
            source: source, matchesBySessionID: [source.targets[0].sessionID: matches], isSearching: false
        )
        XCTAssertEqual(snapshot.sections.map(\.matches.count), [1, 50])
        XCTAssertEqual(matches.first?.textRange, chapters[0].range(of: "needle", options: .backwards))
        for (index, section) in snapshot.sections.enumerated() {
            XCTAssertEqual(section.title, SearchLocation.chapter(index).title)
            for match in section.matches {
                XCTAssertEqual(match.location, .chapter(index))
                XCTAssertEqual(match.matchedText, "needle")
                XCTAssertEqual(chapters[index].substring(with: match.textRange), "needle")
            }
        }
    }

    func testMixedSearchSkipsUnreadableChapterAndOnlyLoadsPDFForPageMatches() async throws {
        let epub = try makeEPUB(chapters: ["<p>Needle</p>", "<p>broken", "<p>needle</p>"])
        let pdf = try TestPDFFixtures.makeSearchablePDF(named: "mixed-search", pages: ["needle"])
        defer { try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent()) }
        let source = SearchSnapshotSource(
            query: "needle", scope: .allOpen, options: .default,
            targets: [epub, pdf].map { .init(sessionID: UUID(), sessionTitle: $0.lastPathComponent, url: $0, fileSnapshot: nil) }
        )
        let operation = DocumentSearchOperation(source: source) { target in
            XCTAssertEqual(target.url, pdf)
            return PDFDocument(url: target.url)
        }
        let completed = expectation(description: "Both files searched")
        operation.onUpdate = { results, isSearching in
            guard !isSearching else { return }
            let snapshot = SearchSnapshot.make(source: source, matchesBySessionID: results, isSearching: false)
            XCTAssertEqual(snapshot.sections.map(\.title), [epub.lastPathComponent, pdf.lastPathComponent])
            XCTAssertEqual(snapshot.sections.flatMap(\.matches).map(\.location), [.chapter(0), .chapter(2), .page(0)])
            completed.fulfill()
        }
        operation.start()
        await fulfillment(of: [completed], timeout: 3)
        operation.cancel()
    }

    func testDenseEPUBSearchLimitsResultsAndRetainsLastHitOffset() throws {
        let url = try makeEPUB(chapters: ["<p>" + String(repeating: "字", count: EPUBSearch.matchLimit + 1) + "</p>"])
        let id = UUID()
        let source = SearchSnapshotSource(query: "字", scope: .currentDocument, options: .default,
            targets: [.init(sessionID: id, sessionTitle: "Book", url: url, fileSnapshot: nil)])
        let matches = EPUBSearch.matches(in: url, query: source.query, options: source.options)
        let snapshot = SearchSnapshot.make(source: source, matchesBySessionID: [id: matches], isSearching: false)
        XCTAssertTrue(snapshot.reachedEPUBLimit)
        XCTAssertEqual(snapshot.totalMatches, EPUBSearch.matchLimit)
        XCTAssertEqual(matches.last?.textRange.location, EPUBSearch.matchLimit - 1)
        XCTAssertEqual(snapshot.sections.first?.matches.last?.matchedText, "字")
    }

    func testWholeWordPreviewUsesAcceptedSelectionLocation() async throws {
        let url = try TestPDFFixtures.makeSearchablePDF(
            named: "whole-word-preview",
            pages: ["needles decoy " + String(repeating: "padding ", count: 10) + "needle target"]
        )
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let sessionID = UUID()
        let source = SearchSnapshotSource(
            query: "needle",
            scope: .currentDocument,
            options: SearchOptions(matchesWholeWords: true),
            targets: [SearchSnapshotSource.Target(
                sessionID: sessionID,
                sessionTitle: "Preview",
                url: url,
                fileSnapshot: PDFFileSnapshot(url: url)
            )]
        )
        let operation = DocumentSearchOperation(source: source)
        let completed = expectation(description: "Search completed")
        var matches: [DocumentSearchMatch] = []
        operation.onUpdate = { results, isSearching in
            guard !isSearching else { return }
            matches = results[sessionID, default: []]
            completed.fulfill()
        }
        operation.start()
        await fulfillment(of: [completed], timeout: 3)
        operation.cancel()

        XCTAssertEqual(matches.count, 1)
        let match = try XCTUnwrap(matches.first)
        XCTAssertTrue(match.preview.text.contains("needle target"), match.preview.text)
        XCTAssertFalse(match.preview.text.contains("decoy"), match.preview.text)
    }
}
