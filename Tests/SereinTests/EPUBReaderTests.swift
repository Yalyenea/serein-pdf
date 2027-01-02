import AppKit
import SereinEPUB
import XCTest
@testable import Serein

@MainActor
final class EPUBReaderTests: XCTestCase {
    func testLazyOpeningAndLastPaneReleasesArchive() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let pdf = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "mixed"))
        let book = try store.open(documentAt: makeEPUB())
        let blank = store.newBlankTab()
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        XCTAssertNil(book.epub?.publication)
        XCTAssertNil(reader.epubReader)
        XCTAssertNil(book.fileSnapshot)
        XCTAssertThrowsError(try store.pdfDocument(for: book.id))
        store.selectSessions([pdf.id, book.id], in: id)
        XCTAssertEqual(store.selectedPDFSessionIDs(in: id), [pdf.id])
        XCTAssertFalse(store.canStartContinuousReadingFromSelection(in: id))

        weak var archive: EPUBPublication?
        weak var viewport: EPUBReader?
        try autoreleasepool {
            store.activate(sessionID: book.id)
            let epub = try XCTUnwrap(reader.epubReader)
            try wait { epub.excerpt != nil }
            archive = epub.publication
            viewport = epub
            XCTAssertNotNil(epub.textView.textLayoutManager)
            XCTAssertNil(reader.pdfView.document)
            XCTAssertTrue(ReaderShortcutsController.shouldHandlePlainShortcut(for: epub.textView))
            XCTAssertTrue(workspace.toggleReadingFocusMode())
            XCTAssertTrue(reader.testingReadingFocusIsEnabled)
            XCTAssertNotNil(reader.visibleReadingFocusPageCenter())
            store.activate(sessionID: blank.id)
        }
        try wait { viewport == nil && archive == nil }
        XCTAssertNil(reader.epubReader)
        XCTAssertTrue(store.pdfDocumentCache.isEmpty)
        store.activate(sessionID: pdf.id)
        XCTAssertNotNil(reader.pdfView.document)
        XCTAssertNil(reader.epubReader)
    }

    func testSplitSharesPublicationButRestoresIndependentLocationsAndTextSizes() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(persistence: persistence)
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>A</p>", "<p>B</p>"]))
        let ws = makeWorkspace(store)
        let first = try XCTUnwrap(ws.primaryReaderViewController.epubReader)
        try wait { first.excerpt != nil }
        XCTAssertTrue(ws.splitActivePane(layout: .sideBySide))
        let second = try XCTUnwrap(ws.activeReaderViewController().epubReader)
        XCTAssertTrue(first !== second)
        XCTAssertTrue(first.publication === second.publication)
        try wait { second.excerpt != nil }
        XCTAssertTrue(ws.goToPage(1))
        try wait { second.position.chapter == 1 }
        ws.zoomIn()
        XCTAssertEqual(first.position, .start)
        XCTAssertEqual(first.scale, 1)
        XCTAssertEqual(second.scale, 1.1, accuracy: 0.001)
        XCTAssertEqual(second.textView.string, "B")
        store.flushPersistence()
        let data = try JSONEncoder().encode(XCTUnwrap(persistence.state))
        persistence.state = try JSONDecoder().decode(PersistedDocumentStoreState.self, from: data)
        let restored = makeIsolatedDocumentStore(persistence: persistence)
        try restored.restorePersistedState()
        XCTAssertEqual(restored.session(for: book.id)?.epubPosition, .start)
        XCTAssertEqual(restored.session(for: second.sessionID)?.epubPosition?.chapter, 1)
        XCTAssertEqual(restored.session(for: second.sessionID)?.zoomScale, second.scale)
        XCTAssertNil(restored.session(for: second.sessionID)?.epub?.publication)
        ws.exitSplit()
        try wait { ws.activeReaderViewController().epubReader?.textView.string == "B" }
        XCTAssertEqual(ws.activeReaderViewController().epubReader?.scale, second.scale)
    }

    func testLinksOutlineSearchAndHistoryShareUTF16Coordinates() throws {
        let store = makeIsolatedDocumentStore()
        let body = String(repeating: "<p>第一段 contains a sentence.</p>", count: 1100)
        let url = try makeEPUB(chapters: [
            #"<p><a href="chapter2.xhtml#note">See note</a></p>"#,
            body + #"<p id="note">🌿 Footnote</p>"# + body
        ])
        let session = try store.open(documentAt: url)
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt != nil }
        let link = try XCTUnwrap(epub.textView.textStorage?.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertTrue(epub.textView(epub.textView, clickedOnLink: link, at: 0))
        try wait { epub.position.chapter == 1 }
        let anchor = try XCTUnwrap(store.session(for: session.id)?.epubAnchors["note"])
        XCTAssertEqual(epub.position.offset, anchor)
        XCTAssertGreaterThan(anchor, 16_384)
        XCTAssertLessThanOrEqual(epub.textView.string.utf16.count, 16_384)
        XCTAssertTrue(reader.canGoBack)
        reader.navigateBack()
        try wait { epub.position.chapter == 0 }
        reader.navigateForward()
        try wait { epub.position.offset == anchor }
        let title = try XCTUnwrap(store.outlineTreeForSidebar(in: store.defaultWindowID).first?.destination)
        XCTAssertTrue(workspace.navigate(to: .init(sessionID: session.id, destination: title)))
        try wait { epub.position.chapter == 0 }
        store.updateSearch(query: "Footnote", scope: .currentDocument, in: store.defaultWindowID)
        waitForDocumentSearch(in: store)
        let match = try XCTUnwrap(store.searchSnapshot(in: store.defaultWindowID).sections.first?.matches.first)
        XCTAssertEqual(match.location, .chapter(1))
        XCTAssertNil(store.searchSelection(for: match))
        epub.select(chapter: 1, range: match.textRange, recordHistory: true)
        try wait { reader.selectedText == "Footnote" }
        XCTAssertEqual(epub.position.offset, anchor + "🌿 ".utf16.count)
        reader.zoomIn()
        XCTAssertEqual(reader.selectedText, "Footnote")
        XCTAssertTrue(store.pdfDocumentCache.isEmpty)
    }

    func testMissingImageAndBrokenLinkLeaveTheTextAndHistoryIntact() throws {
        let store = makeIsolatedDocumentStore()
        let url = try makeEPUB(chapters: [
            #"<p><a href="chapter2.xhtml#missing">Note</a></p><img src="lost.png" alt="Map"/><p>After</p>"#,
            "<p>Chapter 2</p>"
        ])
        let session = try store.open(documentAt: url)
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt != nil }
        let text = "Note\n\u{FFFC}\nAfter"
        XCTAssertEqual(epub.textView.string, text)
        XCTAssertEqual(epub.excerpt?.runs.last?.image?.alternative, "Map")
        let storage = try XCTUnwrap(epub.textView.textStorage)
        let attachment = try XCTUnwrap(storage.attribute(.attachment, at: 5, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.image?.accessibilityDescription, "Map")
        XCTAssertNotNil(storage.attribute(.toolTip, at: 5, effectiveRange: nil))
        let link = try XCTUnwrap(storage.attribute(.link, at: 0, effectiveRange: nil))
        var notice: String?
        epub.onNotice = { notice = $0 }
        XCTAssertTrue(epub.textView(epub.textView, clickedOnLink: link, at: 0))
        try wait { notice != nil }
        XCTAssertEqual(epub.textView.string, text)
        XCTAssertEqual(store.session(for: session.id)?.epubPosition, .start)
        XCTAssertFalse(reader.canGoBack)
        XCTAssertTrue(reader.goToNextPage())
        try wait { epub.textView.string == "Chapter 2" }
    }

    func testCanTurnBothWaysPastAnUnreadableChapter() throws {
        let store = makeIsolatedDocumentStore()
        let url = try makeEPUB(chapters: ["<p>First</p>", "<p>Broken", "<p>Last</p>"])
        _ = try store.open(documentAt: url)
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.textView.string == "First" }
        XCTAssertTrue(reader.goToNextPage())
        try wait { epub.position.chapter == 1 && epub.excerpt == nil }
        XCTAssertFalse(epub.textView.string.isEmpty)
        XCTAssertEqual(reader.pdfContainerView.pageCounterView.displayText, "§ 2 / 3")
        XCTAssertTrue(reader.goToNextPage())
        try wait { epub.textView.string == "Last" }
        XCTAssertTrue(reader.goToPreviousPage())
        try wait { epub.position.chapter == 1 && epub.excerpt == nil }
        XCTAssertTrue(reader.goToPreviousPage())
        try wait { epub.textView.string == "First" }
        XCTAssertFalse(reader.canGoBack)
    }

    func testSearchSelectsTheWholeMatchAcrossAnExcerptBoundary() throws {
        let store = makeIsolatedDocumentStore()
        let body = String(repeating: "x", count: 16_382) + "ne<em>edle</em>📖"
        _ = try store.open(documentAt: makeEPUB(chapters: ["<p>\(body)</p>"]))
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt?.range.length == 16_384 }
        store.updateSearch(query: "needle", scope: .currentDocument, in: store.defaultWindowID)
        waitForDocumentSearch(in: store)
        let match = try XCTUnwrap(store.searchSnapshot(in: store.defaultWindowID).sections.first?.matches.first)
        epub.select(chapter: 0, range: match.textRange, recordHistory: true)
        try wait { reader.selectedText == "needle" }
        XCTAssertEqual(epub.position.offset, 16_382)
        XCTAssertEqual(epub.textView.selectedRange(), match.textRange)
        XCTAssertEqual(epub.textView.string.utf16.count, 16_388)
        XCTAssertTrue(epub.advance(by: 1))
        try wait { epub.excerpt?.text.hasSuffix("📖") == true }
    }

    func testRapidBackAndForwardRetainIntermediateStopsAndIgnoreNoOpJumps() throws {
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeEPUB(chapters: ["<p>A</p>", "<p>B</p>", "<p>C</p>"]))
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt != nil }
        for index in 0...2 {
            var updated = false
            epub.onStatusChange = { updated = true }
            XCTAssertTrue(reader.goToPage(index))
            try wait { updated }
            XCTAssertEqual(epub.position.chapter, index)
            XCTAssertEqual(reader.canGoBack, index > 0)
        }
        reader.navigateBack()
        reader.navigateBack()
        try wait { epub.position.chapter == 0 }
        XCTAssertFalse(reader.canGoBack)
        reader.navigateForward()
        try wait { epub.position.chapter == 1 }
        XCTAssertTrue(reader.canGoForward)
        reader.navigateForward()
        try wait { epub.position.chapter == 2 }
        XCTAssertFalse(reader.canGoForward)
    }

    func testHistoryStaysOnTheSecondTabAfterMergingWindowsWithTheSameBook() throws {
        let store = makeIsolatedDocumentStore()
        let target = store.defaultWindowID
        let source = store.createWindow()
        let book = try makeEPUB(chapters: ["<p>A</p>", "<p>B</p>", "<p>C</p>"])
        let first = try store.open(documentAt: book, in: target)
        let second = try store.open(documentAt: book, in: source)
        store.mergeAllWindows(into: target)
        store.activateTab(sessionID: second.id, in: target)
        let workspace = makeWorkspace(store)
        let reader = workspace.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt != nil }
        XCTAssertEqual(reader.displayedSessionID, second.id)
        reader.goToLastPage()
        try wait { epub.position.chapter == 2 }
        var displayed = false
        epub.onStatusChange = { displayed = true }
        reader.goToLastPage()
        try wait { displayed }
        XCTAssertEqual(reader.testingNavigationBackSessionIDs, [second.id])
        reader.navigateBack()
        try wait { reader.epubReader?.position == .start }
        XCTAssertEqual(reader.displayedSessionID, second.id)
        reader.navigateForward()
        try wait { reader.epubReader?.position.chapter == 2 }
        XCTAssertEqual(reader.displayedSessionID, second.id)
        XCTAssertEqual(store.session(for: first.id)?.epubPosition, .start)
    }

    func testLongChapterTurnAndReturnWithoutBreakingComposedCharacters() throws {
        let text = String(repeating: "café👨‍👩‍👧‍👧", count: 1700)
        let url = try makeEPUB(chapters: ["<p>\(text)</p>", "<p>Last</p>"])
        let book = try EPUBBook(url: url)
        let chapter = try book.chapter(at: 0)
        let first = try EPUBExcerpt(chapter: chapter, at: 0, in: book)
        let second = try EPUBExcerpt(chapter: chapter, at: NSMaxRange(first.range), in: book)
        XCTAssertEqual(first.text + second.text, text)
        XCTAssertEqual(String(text.prefix(first.text.count)), first.text)
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: url)
        let ws = makeWorkspace(store)
        let reader = ws.activeReaderViewController()
        let epub = try XCTUnwrap(reader.epubReader)
        try wait { epub.excerpt?.range == first.range }
        epub.go(to: .init(chapter: 0, offset: second.range.location), recordHistory: false)
        try wait { epub.excerpt?.range == second.range }
        XCTAssertTrue(reader.goToPreviousPage())
        try wait { epub.excerpt?.range == first.range }
        reader.goToLastPage()
        try wait { epub.textView.string == "Last" }
        XCTAssertEqual(store.session(for: session.id)?.epubPosition?.chapter, 1)
        XCTAssertEqual(reader.pdfContainerView.pageCounterView.displayText, "§ 2 / 2")
        reader.goToFirstPage()
        try wait { epub.position == .start }
    }

    func testRenameReopenAndReadingRecordPreserveFormat() throws {
        let states = TestInMemoryReadingStateStore()
        let store = makeIsolatedDocumentStore(readingStateStore: states)
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>a</p>", "<p>b</p>"]))
        let position = EPUBPosition(chapter: 1, offset: 0)
        store.updateEPUBPosition(position, scaleFactor: 1.25, for: book.id)
        store.renameSession("Renamed", for: book.id)
        let renamed = try XCTUnwrap(store.session(for: book.id)?.url)
        XCTAssertEqual(renamed.lastPathComponent, "Renamed.epub")
        XCTAssertEqual(try EPUBBook(url: renamed).title, "Sample")
        XCTAssertEqual(states.states[renamed]?.readingPosition, .epub(position))
        store.close(sessionID: book.id)
        let reopened = try store.open(documentAt: renamed)
        XCTAssertEqual(reopened.epubPosition, position)
        XCTAssertEqual(reopened.zoomScale, 1.25)
    }

    func testAllOpenMatchFromPDFWaitsForTheEPUBAndHistoryReturnsToPDF() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>Cover</p>", "<p>见 Appendix.</p>"]))
        let pdf = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "other", pageCount: 2))
        let split = SplitViewController(documentStore: store)
        split.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
        split.view.layoutSubtreeIfNeeded()
        let reader = split.readerViewController
        XCTAssertTrue(reader.goToPage(1))
        store.updateSearch(query: "Appendix", scope: .allOpen, in: id)
        waitForDocumentSearch(in: store)
        // A short final page leaves part of the preceding page at the viewport top.
        let viewport = try XCTUnwrap(reader.currentPosition)
        let page = try XCTUnwrap(reader.pdfView.currentPage)
        XCTAssertEqual(reader.pdfView.document?.index(for: page), 1)
        XCTAssertNil(book.epub?.publication)
        XCTAssertTrue(split.findNextMatch())
        try wait { reader.selectedText == "Appendix" }
        XCTAssertEqual(reader.epubReader?.position.chapter, 1)
        reader.navigateBack()
        XCTAssertEqual(reader.displayedSessionID, pdf.id)
        XCTAssertTrue(reader.pdfView.currentPage === page)
        XCTAssertEqual(reader.currentPosition?.pageIndex, viewport.pageIndex)
        XCTAssertEqual(try XCTUnwrap(reader.currentPosition).pointY, viewport.pointY, accuracy: 1)
        reader.navigateForward()
        try wait { reader.epubReader?.position.chapter == 1 && reader.epubReader?.excerpt != nil }
        XCTAssertEqual(reader.displayedSessionID, book.id)
    }

    func testAllOpenSearchFocusesTheVisibleBookWithoutReplacingTheOtherPane() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let other = try store.open(documentAt: makeEPUB(chapters: ["<p>First</p>", "<p>Second</p>"]))
        let book = try store.open(documentAt: makeEPUB(chapters: ["<p>needle and needle</p>"]))
        let split = SplitViewController(documentStore: store, windowID: id)
        split.view.frame = NSRect(x: 0, y: 0, width: 1400, height: 800)
        split.view.layoutSubtreeIfNeeded()
        let workspace = split.readerWorkspaceViewController
        let first = try XCTUnwrap(workspace.activeReaderViewController().epubReader)
        try wait { first.excerpt != nil }
        XCTAssertTrue(workspace.splitActivePane(layout: .sideBySide, sessionID: other.id))
        let second = try XCTUnwrap(workspace.activeReaderViewController().epubReader)
        try wait { second.excerpt != nil }
        XCTAssertTrue(workspace.goToPage(1))
        try wait { second.position.chapter == 1 }
        store.updateSearch(query: "needle", scope: .allOpen, in: id)
        waitForDocumentSearch(in: store)
        XCTAssertTrue(split.findNextMatch())
        try wait { first.textView.selectedReaderText == "needle" }
        XCTAssertEqual(store.activeSessionID(in: id), book.id)
        XCTAssertTrue(workspace.allReaderViewControllers.contains { $0.epubReader === second })
        XCTAssertEqual(second.position.chapter, 1)
        XCTAssertTrue(split.findNextMatch())
        try wait { first.textView.selectedRange().location == 11 }
        workspace.exitSplit()
        XCTAssertTrue(workspace.splitActivePane(layout: .sideBySide))
        let clone = try XCTUnwrap(workspace.activeReaderViewController().epubReader)
        try wait { clone.excerpt != nil }
        XCTAssertNotEqual(first.sessionID, clone.sessionID)
        XCTAssertNotNil(clone.textView.textStorage?.attribute(.backgroundColor, at: 11, effectiveRange: nil))
        XCTAssertTrue(split.findNextMatch())
        try wait { clone.textView.selectedReaderText == "needle" }
        XCTAssertEqual(store.activeSessionID(in: id), clone.sessionID)
    }

    func testChangingBothSidebarsAndFontPreservesVisibleText() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let text = String(repeating: "<p>读到这里，调整字号或侧栏宽度后，这一段应当留在视野中。</p>", count: 450)
        let session = try store.open(documentAt: makeEPUB(chapters: [text]))
        let split = SplitViewController(documentStore: store, windowID: id)
        let window = NSWindow(contentViewController: split)
        window.setContentSize(NSSize(width: 1230, height: 788))
        defer { window.close() }
        window.layoutIfNeeded()
        let epub = try XCTUnwrap(split.readerViewController.epubReader)
        try wait { epub.excerpt != nil }
        epub.contentView.scroll(to: NSPoint(x: 0, y: 10))
        epub.flushPosition()
        XCTAssertEqual(epub.position, .start)
        epub.contentView.scroll(to: NSPoint(x: 0, y: 1600))
        window.setContentSize(NSSize(width: 1050, height: 788))
        window.layoutIfNeeded()
        try wait { epub.position.offset > 0 }
        XCTAssertGreaterThan(epub.contentView.bounds.minY, 1000)
        let anchor = EPUBPosition(chapter: 0, offset: 3200)
        epub.go(to: anchor, recordHistory: false)
        try wait { epub.position == anchor }
        epub.zoom(by: 1.1)
        for visible in [false, true] {
            store.setLeftSidebarVisible(visible)
            store.setRightSidebarVisible(visible)
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            let top = epub.textView.characterIndexForInsertion(at: NSPoint(
                x: epub.textView.textContainerOrigin.x + 1, y: epub.contentView.bounds.minY + 7
            ))
            XCTAssertLessThan(abs(top - anchor.offset), 60)
            XCTAssertEqual(store.session(for: session.id)?.epubPosition, anchor)
        }
    }

    private func makeWorkspace(_ store: DocumentStore) -> ReaderWorkspaceViewController {
        let workspace = ReaderWorkspaceViewController(documentStore: store, windowID: store.defaultWindowID)
        workspace.view.frame = NSRect(x: 0, y: 0, width: 910, height: 560)
        workspace.view.layoutSubtreeIfNeeded()
        return workspace
    }

    private func wait(_ ready: () -> Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date().addingTimeInterval(3)
        while !ready(), Date() < deadline {
            autoreleasepool { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        if !ready() {
            XCTFail("Reading state did not settle", file: file, line: line)
            throw CocoaError(.fileReadUnknown)
        }
    }
}
