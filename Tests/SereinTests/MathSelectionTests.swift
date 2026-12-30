import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class MathSelectionTests: XCTestCase {
    func testDoubleClickSelectsWholeMatrixAndActualAnnotationHasOneRectangle() async throws {
        let fixture = try Fixture(try MathFixtures.document(), page: 9)
        defer { fixture.window.close() }
        let run = try fixture.formula()
        let center = CGPoint(x: run.bounds.midX, y: run.bounds.midY)
        try fixture.gesture(from: center, clicks: 2)
        let view = fixture.view
        let page = fixture.page
        let selection = try XCTUnwrap(view.currentSelection as? MathPDFSelection)
        let rect = try XCTUnwrap(selection.rects(on: page).first)
        XCTAssertTrue(rect.contains(run.bounds))
        XCTAssertNotNil(view.selectionOverlay)
        let overlay = try XCTUnwrap(view.selectionOverlay)
        let layer = try XCTUnwrap(overlay.layer as? CAShapeLayer)
        let path = try XCTUnwrap(layer.path)
        XCTAssertEqual(layer.fillColor?.alpha, 0.25)
        XCTAssertTrue(path.contains(overlay.convert(view.convert(center, from: page), from: view)))
        view.scaleFactor = 1.5
        view.layoutDocumentView()
        XCTAssertTrue(layer.path?.contains(overlay.convert(view.convert(center, from: page), from: view)) == true)
        let copy = try XCTUnwrap(selection.copy() as? MathPDFSelection)
        XCTAssertEqual(copy.rects(on: page), [rect])
        let result = await view.mathPages.copy(copy, in: fixture.document)
        XCTAssertEqual(result?.text, #"$$\begin{pmatrix} a & b \\ c & d \end{pmatrix}$$"#)
        let records = HighlightService.applyHighlight(to: copy)
        XCTAssertEqual(records.map(\.annotation.bounds), [rect])
        XCTAssertEqual(HighlightService.buildHighlightGroups(in: fixture.document).count, 1)
        view.clearSelection()
        XCTAssertNil(view.selectionOverlay)
    }

    func testDragForwardAndBackwardThroughEquationAcrossRotations() async throws {
        for angle in [0, 90, 180, 270] {
            let fixture = try Fixture(try MathFixtures.document(), page: 7, rotation: angle)
            defer { fixture.window.close() }
            let run = try fixture.formula()
            let first = CGPoint(x: run.bounds.minX - 1, y: run.bounds.midY)
            let last = CGPoint(x: run.bounds.maxX + 1, y: run.bounds.midY)
            for (start, end) in [(first, last), (last, first)] {
                try fixture.gesture(from: start, to: end)
                let selected = try XCTUnwrap(fixture.view.currentSelection as? MathPDFSelection, "Angle \(angle)")
                XCTAssertTrue(selected.rects(on: fixture.page).first?.contains(run.bounds) == true)
                let copied = await fixture.view.mathPages.copy(selected, in: fixture.document)
                XCTAssertEqual(copied?.text, #"$$\int_{-\infty}^{\infty}e^{-x^2}\,dx = \sqrt{\pi}$$"#, "Angle \(angle)")
            }
        }
    }

    func testMathMissingFromNativeStringRetainsGeometryWithoutBorrowingTheAdjacentWord() async throws {
        let fixture = try Fixture(try MathFixtures.document())
        defer { fixture.window.close() }
        let page = fixture.page
        let raw = try XCTUnwrap(PDFMathScanner.read(XCTUnwrap(page.pageRef)))
        // Simulate a page whose font has no PDFKit text ranges, using the
        // same drawing and selection the view will later resolve on the page.
        let text = try XCTUnwrap(MathPageText(PDFPage()))
        let parsed = try MathSelectionPage(raw, text: text)
        let run = try fixture.formula()
        let point = CGPoint(x: run.bounds.midX, y: run.bounds.midY)
        let hit = try XCTUnwrap(parsed.layout.formula(at: point))
        let selection = MathPDFSelection(document: fixture.document)
        XCTAssertTrue(selection.append(hit, of: parsed, on: page))
        XCTAssertEqual(selection.numberOfTextRanges(on: page), 0)
        XCTAssertEqual(selection.pages, [page])
        fixture.view.currentSelection = selection
        let captured = try XCTUnwrap(fixture.view.currentSelection?.copy() as? MathPDFSelection)
        XCTAssertTrue(fixture.view.canCopyAsLaTeX)
        XCTAssertTrue(captured.bounds(for: page).contains(point))
        XCTAssertNotNil(fixture.view.selectionOverlay)
        let copy = await fixture.view.mathPages.copy(captured, in: fixture.document)
        XCTAssertEqual(copy?.text, "$x_i^2$")
        XCTAssertEqual(HighlightService.applyHighlight(to: captured).count, 1)
        let native = try MathFixtures.whole(page)
        fixture.view.setCurrentSelection(native, animate: false)
        XCTAssertEqual(fixture.view.currentSelection?.string, native.string)
        XCTAssertNil(fixture.view.selectionOverlay)
        fixture.view.setCurrentSelection(nil, animate: false)
        XCTAssertNil(fixture.view.currentSelection)
        fixture.view.currentSelection = selection
        fixture.view.clearSelection()
        XCTAssertNil(fixture.view.currentSelection)
        XCTAssertNil(fixture.view.selectionOverlay)
    }

    func testRightClickOnFormulaWithoutPriorSelectionAndOrdinaryWordOutsideIt() throws {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: MathFixtures.url())
        let fixture = try Fixture(try store.pdfDocument(for: session.id), page: 9)
        defer { fixture.window.close() }
        let controller = ReaderAnnotationInteractionController(documentStore: store, pdfView: fixture.view)
        controller.activeSessionID = session.id
        func menu(_ point: CGPoint) throws -> NSMenu {
            let location = fixture.view.convert(fixture.view.convert(point, from: fixture.page), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
                timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            return try XCTUnwrap(controller.makeContextMenu(for: event))
        }
        let cell = try XCTUnwrap(fixture.page.selectionForWord(at: CGPoint(x: 200, y: 180)) ??
            fixture.document.findString("b", withOptions: []).first { $0.pages.first === fixture.page && $0.bounds(for: fixture.page).midY < 205 })
        let bounds = cell.bounds(for: fixture.page)
        XCTAssertNil(fixture.view.currentSelection)
        let items = try menu(CGPoint(x: bounds.midX, y: bounds.midY))
        XCTAssertNotNil(items.item(withTitle: "Copy as LaTeX"))
        XCTAssertTrue(fixture.view.currentSelection is MathPDFSelection)
        let word = try XCTUnwrap(fixture.document.findString("Some", withOptions: []).first { $0.pages.first === fixture.page })
        let start = word.bounds(for: fixture.page)
        _ = try menu(CGPoint(x: start.midX, y: start.midY))
        XCTAssertEqual(fixture.view.currentSelection?.string, "Some")
        XCTAssertNil(fixture.view.selectionOverlay)
        let formula = try XCTUnwrap(fixture.view.selectFormula(at: CGPoint(x: bounds.midX, y: bounds.midY), on: fixture.page))
        store.noteHighlightsAdded(HighlightService.applyHighlight(to: formula), for: session.id)
        let marked = try menu(CGPoint(x: bounds.midX, y: bounds.midY))
        XCTAssertNotNil(marked.item(withTitle: "Copy Snippet"))
        XCTAssertNotNil(marked.item(withTitle: "Copy as LaTeX"))
        XCTAssertEqual(fixture.view.currentSelection?.string, "Some")
    }

    func testPartialDragDoesNotTakeRestOfFraction() async throws {
        let fixture = try Fixture(try MathFixtures.document(), page: 2)
        defer { fixture.window.close() }
        let run = try fixture.formula()
        let row = try XCTUnwrap(run.rows.first?.first?.rows.first)
        let a = CGPoint(x: row[0].bounds.minX, y: row[0].bounds.midY)
        let b = CGPoint(x: row[1].bounds.maxX, y: row[1].bounds.midY)
        try fixture.gesture(from: a, to: b)
        let selected = try XCTUnwrap(fixture.view.currentSelection as? MathPDFSelection)
        let copied = await fixture.view.mathPages.copy(selected, in: fixture.document)
        XCTAssertEqual(copied?.text, "$x+$")
        let rect = try XCTUnwrap(selected.rects(on: fixture.page).first)
        XCTAssertFalse(rect.intersects(run.rows[0][0].rows[1][0].bounds))
    }

    func testDraggingOverOnlyOneBracketKeepsThePairAndInnerTextIsStillSelectable() async throws {
        let fixture = try Fixture(try MathFixtures.document(), page: 6)
        defer { fixture.window.close() }
        let row = try XCTUnwrap(try fixture.formula().rows.first)
        let open = try XCTUnwrap(row.firstIndex { $0.fence == "(" })
        let close = try XCTUnwrap(row.firstIndex { $0.fence == ")" })
        let inner = row[open + 1].bounds
        for (left, right, expected) in [(row[open].bounds.minX, inner.maxX, "$(x)$"),
                                        (row[close].bounds.maxX, inner.minX, "$(x)$"),
                                        (inner.minX, inner.maxX, "$x$")] {
            try fixture.gesture(from: CGPoint(x: left, y: inner.midY), to: CGPoint(x: right, y: inner.midY))
            let selection = try XCTUnwrap(fixture.view.currentSelection)
            let result = await fixture.view.mathPages.copy(selection, in: fixture.document)
            XCTAssertEqual(result?.text, expected)
        }
    }

    func testFullWidthAlignedEquationsAboveAndMatrixBelowTwoColumns() async throws {
        let fixture = try Fixture(try MathFixtures.document("reading"))
        defer { fixture.window.close() }
        let page = fixture.page
        let cache = fixture.view.mathPages
        let all = await cache.copy(try MathFixtures.whole(page), in: fixture.document)
        let text = try XCTUnwrap(all?.text)
        XCTAssertEqual(all?.preserved, 0, text)
        XCTAssertTrue(text.contains(#"\begin{aligned} \mu &= \frac{1}{n}\sum_{i = 1}^{n}x_i,"#), text)
        XCTAssertTrue(text.contains(#"\sigma = \sqrt{\sigma^2}"#), text)
        XCTAssertTrue(text.contains(#"R(\theta)\begin{bmatrix} x \\ y \end{bmatrix} = \begin{bmatrix}"#), text)
        XCTAssertTrue(text.contains(#"quotient $\frac{x + 1}{y - 1}$"#), text)
        XCTAssertTrue(text.contains(#"$S_h = T_h + (T_h - T_{2h})/3$"#), text)
        XCTAssertTrue(text.contains(#"$u_i, v_i$ in one expression"#), text)
        XCTAssertTrue(text.contains(#"$s = x + y,$ $t = x - y$"#), text)
        XCTAssertTrue(text.contains(#"$(x, y)$"#), text)
        XCTAssertFalse(text.contains(#"\frac{\text{Method"#), text)
        let left = try XCTUnwrap(text.range(of: "This completes"))
        let right = try XCTUnwrap(text.range(of: "A second sample"))
        let after = try XCTUnwrap(text.range(of: "A change of basis"))
        XCTAssertTrue(left.upperBound < right.lowerBound && right.upperBound < after.lowerBound)
        try fixture.gesture(from: CGPoint(x: 63, y: 562), to: CGPoint(x: 266, y: 454))
        let selection = try XCTUnwrap(fixture.view.currentSelection as? MathPDFSelection)
        let content = await cache.copy(selection, in: fixture.document)
        XCTAssertEqual(content?.recognized, 3, content?.text ?? "")
        XCTAssertFalse(content?.text.contains("noon") == true)
        XCTAssertTrue(selection.rects(on: page).allSatisfy { $0.maxX < 300 })
    }

    func testSmallTypeTableAcrossTheGutterKeepsDecimalNumbersTogether() async throws {
        var content = """
            190 278 0.5 80 re f 410 278 0.5 80 re f
            44 335 512 0.5 re f 44 310 512 0.5 re f
            BT /F 8 Tf
            1 0 0 1 55 342 Tm (Method) Tj 1 0 0 1 286 342 Tm (Value) Tj 1 0 0 1 445 342 Tm (Units) Tj
            1 0 0 1 55 321 Tm (Sample) Tj 1 0 0 1 295 321 Tm (6.75) Tj 1 0 0 1 445 321 Tm (ms) Tj
            1 0 0 1 55 291 Tm (Control) Tj 1 0 0 1 295 291 Tm (3.25) Tj 1 0 0 1 445 291 Tm (ms) Tj
            /F 12 Tf
            """
        for y in stride(from: 247, to: 126, by: -15) {
            content += " 1 0 0 1 40 \(y) Tm (Left column continues to here.) Tj"
            content += " 1 0 0 1 344 \(y) Tm (Right column continues to end.) Tj"
        }
        let document = try MathFixtures.page(content + " ET", fonts: "/F << /Type /Font /Subtype /Type1 /BaseFont /Courier >>")
        let page = try XCTUnwrap(document.page(at: 0))
        let cache = MathPageCache()
        let parsed = try XCTUnwrap(cache.forInteraction(page))
        let text = parsed.layout.copy().text
        XCTAssertTrue(text.contains("| Sample | 6.75 | ms |\n| Control | 3.25 | ms |"), text)
        let slice = try XCTUnwrap(parsed.layout.slice(from: CGPoint(x: 294, y: 323), to: CGPoint(x: 315, y: 323)))
        let selected = MathPDFSelection(document: document)
        XCTAssertTrue(selected.append(slice, of: parsed, on: page))
        let copied = await cache.copy(selected, in: document)
        XCTAssertEqual(copied?.text, "6.75")
        for y in 290...296 {
            let table = try XCTUnwrap(parsed.layout.slice(from: CGPoint(x: 54, y: 344), to: CGPoint(x: 550, y: y)))
            let selectedTable = parsed.layout.copy(selected: table.ids).text
            XCTAssertTrue(selectedTable.hasSuffix("| Control | 3.25 | ms |"), "\(y) \(selectedTable)")
        }
        let body = try XCTUnwrap(parsed.layout.slice(from: CGPoint(x: 39, y: 249), to: CGPoint(x: 299, y: 204)))
        XCTAssertTrue(body.rects.allSatisfy { $0.maxX < 300 })
    }

    func testBothEndsOfAWrappedInlineFormulaSelectThePairAcrossLines() async throws {
        let fixture = try Fixture(try MathFixtures.document("reading"))
        defer { fixture.window.close() }
        for point in [CGPoint(x: 520, y: 279), CGPoint(x: 82, y: 266)] {
            let selection = try XCTUnwrap(fixture.view.selectFormula(at: point, on: fixture.page) as? MathPDFSelection)
            XCTAssertEqual(selection.rects(on: fixture.page).count, 2)
            let copy = await fixture.view.mathPages.copy(selection, in: fixture.document)
            XCTAssertEqual(copy?.recognized, 1)
            XCTAssertEqual(copy?.text, "$S_h = T_h + (T_h - T_{2h})/3$")
        }
    }

    func testCrossingAWrappedFenceIncludesItsPartnerButLeavesTheNextTermAlone() async throws {
        let fixture = try Fixture(try MathFixtures.document("reading"))
        defer { fixture.window.close() }
        let view = fixture.view
        let page = fixture.page
        let parsed = try XCTUnwrap(view.mathPages.forInteraction(page))
        let open = CGPoint(x: 507, y: 279), plus = CGPoint(x: 525, y: 279)
        let close = CGPoint(x: 84.2, y: 266), inner = CGPoint(x: 66, y: 266)
        for (a, b) in [(open, plus), (close, inner)] {
            try fixture.gesture(from: a, to: b)
            let selection = try XCTUnwrap(view.currentSelection as? MathPDFSelection)
            XCTAssertEqual(selection.rects(on: page).count, 2)
            let result = await view.mathPages.copy(selection, in: fixture.document)
            XCTAssertEqual(result?.text, "$(T_h - T_{2h})$")
        }
        let firstRow = try XCTUnwrap(parsed.layout.lines.first(where: \.wrapsNext)?.runs.last)
        let native = try XCTUnwrap(parsed.index.selection(for: IndexSet(firstRow.ids), on: page))
        let partial = await view.mathPages.copy(native, in: fixture.document)
        XCTAssertEqual(partial?.text, native.string)
        XCTAssertEqual(partial?.preserved, 1)
    }

    func testTwoColumnsRetainGutterAndSupportStaggeredRows() throws {
        for stagger in [0, 7] {
            let fixture = try Fixture(try MathFixtures.columns(stagger: stagger))
            defer { fixture.window.close() }
            let layout = try XCTUnwrap(fixture.view.mathPages.forInteraction(fixture.page)?.layout)
            let start = CGPoint(x: 45, y: 308), end = CGPoint(x: 299, y: 242)
            let slice = try XCTUnwrap(layout.slice(from: start, to: end))
            XCTAssertTrue(slice.rects.allSatisfy { $0.maxX < 300 })
            XCTAssertEqual(slice.rects.count, 5)
            let selected = try XCTUnwrap(fixture.view.geometricSelection(from: (fixture.page, start), to: (fixture.page, end)))
            let text = try XCTUnwrap(selected.string)
            XCTAssertTrue(text.contains("Left 1") && text.contains("Left 5"), text)
            XCTAssertFalse(text.contains("Right") || text.contains("Left 6") || text.contains("Heading"), text)
            let reversed = fixture.view.geometricSelection(from: (fixture.page, end), to: (fixture.page, start))
            XCTAssertEqual(reversed?.string, text)
            let marks = HighlightService.applyHighlight(to: selected)
            XCTAssertEqual(marks.count, 5)
            for (i, mark) in marks.enumerated() {
                XCTAssertTrue(marks.dropFirst(i + 1).allSatisfy { !$0.annotation.bounds.intersects(mark.annotation.bounds) })
            }
            let groups = HighlightService.buildHighlightGroups(from: marks)
            XCTAssertEqual(groups.count, 1)
            XCTAssertFalse(groups[0].snippet.contains("Right"), groups[0].snippet)
        }
    }

    func testGutterAnchorWorksInBothDirectionsAndAnIntentionalColumnChangeStillWorks() throws {
        let fixture = try Fixture(try MathFixtures.columns())
        defer { fixture.window.close() }
        let page = fixture.page
        let layout = try XCTUnwrap(fixture.view.mathPages.forInteraction(page)?.layout)
        let gutter = CGPoint(x: 300, y: 308)
        let last = try XCTUnwrap(layout.lines.first { $0.bounds.minX > 300 && abs($0.baseline - 240) < 1 })
        let edge = CGPoint(x: last.bounds.maxX + 0.6, y: 244)
        for (a, b) in [(gutter, edge), (edge, gutter)] {
            try fixture.gesture(from: a, to: b)
            let selected = try XCTUnwrap(fixture.view.currentSelection as? MathPDFSelection)
            let copied = try XCTUnwrap(selected.string)
            XCTAssertTrue(copied.contains("Right 1") && copied.contains("Right 5"), copied)
            XCTAssertFalse(copied.contains("Left") || copied.contains("Right 6"), copied)
            XCTAssertTrue(selected.rects(on: page).allSatisfy { $0.minX > 300 })
        }
        let across = try XCTUnwrap(layout.slice(from: CGPoint(x: 61, y: 196), to: CGPoint(x: 464, y: 308)))
        XCTAssertTrue(across.rects.contains { $0.maxX < 300 })
        XCTAssertTrue(across.rects.contains { $0.minX > 300 })
    }

    func testRotatedMarginLabelCannotTakeTheFirstLetterOfBodyText() throws {
        let document = try MathFixtures.page("""
            BT /F 20 Tf 0 1 -1 0 40 142 Tm (S) Tj
            /F 10 Tf 1 0 0 1 49 151 Tm (S&C requirements remain.) Tj ET
            """)
        let page = try XCTUnwrap(document.page(at: 0))
        let parsed = try XCTUnwrap(MathPageCache().forInteraction(page))
        let passage = try XCTUnwrap(parsed.layout.slice(from: nil, to: nil))
        let selection = MathPDFSelection(document: document)
        XCTAssertTrue(selection.append(passage, of: parsed, on: page))
        XCTAssertEqual(selection.string, "S&C requirements remain.")
    }

    func testNonadjacentCellsAndOutOfOrderLinesDoNotDoubleTint() {
        var rects = (0..<12).map { CGRect(x: 14 * $0, y: 32, width: 12, height: 10) }
        rects.append(CGRect(x: 0, y: 23, width: 12, height: 10))
        rects.append(CGRect(x: 11.9, y: 23, width: 12, height: 10))
        rects.append(CGRect(x: 1, y: 41, width: 10, height: 10))
        MathPage.trimOverlaps(&rects)
        XCTAssertEqual(rects.count, 15)
        for (i, rect) in rects.enumerated() {
            XCTAssertTrue(rects.dropFirst(i + 1).allSatisfy { $0.intersection(rect).isEmpty })
        }
    }

    func testPageEdgesAcrossDiscontinuousRangesAndShiftClick() async throws {
        let fixture = try Fixture(try MathFixtures.document())
        defer { fixture.window.close() }
        let first = fixture.page
        let last = try XCTUnwrap(fixture.document.page(at: 1))
        let initial = try fixture.formula()
        let final = try XCTUnwrap(fixture.view.mathPages.forInteraction(last)?.layout.lines.flatMap(\.runs).first { $0.tex != nil })
        let start = CGPoint(x: initial.bounds.minX - 1, y: initial.bounds.midY)
        let end = CGPoint(x: final.bounds.maxX + 1, y: final.bounds.midY)
        for (a, b) in [((first, start), (last, end)), ((last, end), (first, start))] {
            let selection = try XCTUnwrap(fixture.view.geometricSelection(from: a, to: b))
            let result = await fixture.view.mathPages.copy(selection, in: fixture.document)
            XCTAssertEqual(result?.text, "$x_i^2$ in the middle of a sentence.\n\nSome words come before the formula:\n\n$$E = mc^2$$")
        }
        try fixture.gesture(from: start)
        try fixture.gesture(from: CGPoint(x: initial.bounds.maxX + 1, y: initial.bounds.midY), shift: true)
        let selection = try XCTUnwrap(fixture.view.currentSelection)
        let result = await fixture.view.mathPages.copy(selection, in: fixture.document)
        XCTAssertEqual(result?.text, "$x_i^2$")
    }

    func testRestingBeyondTheEdgeExtendsTheSelectionUntilRelease() throws {
        let fixture = try Fixture(try MathFixtures.document())
        defer { fixture.window.close() }
        let view = fixture.view
        fixture.window.setContentSize(NSSize(width: 710, height: 288))
        view.displayMode = .singlePageContinuous
        view.scaleFactor = 1.4
        view.go(to: fixture.page)
        view.layoutDocumentView()
        view.layoutSubtreeIfNeeded()
        let run = try fixture.formula()
        let start = view.convert(CGPoint(x: run.bounds.midX, y: run.bounds.midY), from: fixture.page)
        let pastEdge = CGPoint(x: view.bounds.midX, y: view.isFlipped ? view.bounds.maxY + 22 : view.bounds.minY - 22)
        let host = try XCTUnwrap(view.documentView)
        func drag(_ type: NSEvent.EventType, _ location: CGPoint, _ n: Int) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(location, to: nil),
                modifierFlags: [], timestamp: Double(n) / 60, windowNumber: fixture.window.windowNumber,
                context: nil, eventNumber: n, clickCount: 1, pressure: 1))
            NSApp.postEvent(event, atStart: true)
            NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp],
                                                         until: .now, inMode: .default, dequeue: true)))
        }
        try drag(.leftMouseDown, start, 1)
        try drag(.leftMouseDragged, pastEdge, 2)
        let first = host.visibleRect.origin.y
        let timeout = Date().addingTimeInterval(1.5)
        while (view.currentSelection?.pages.count ?? 0) < 2 && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(view.currentSelection is MathPDFSelection)
        XCTAssertEqual(view.currentSelection?.pages.count, 2)
        XCTAssertGreaterThan(abs(host.visibleRect.origin.y - first), 1)
        try drag(.leftMouseUp, pastEdge, 3)
        let stopped = host.visibleRect.origin.y
        RunLoop.current.run(until: Date().addingTimeInterval(0.13))
        XCTAssertEqual(host.visibleRect.origin.y, stopped, accuracy: 0.1)
    }

    func testExtendingAcrossWholePagesKeepsPageOrderAndLimitsTheOverlayToVisibleInk() async throws {
        let fixture = try Fixture(try MathFixtures.document())
        defer { fixture.window.close() }
        let view = fixture.view
        view.displayMode = .singlePageContinuous
        view.layoutDocumentView()
        let first = try fixture.formula()
        let start = CGPoint(x: first.bounds.minX - 1, y: first.bounds.midY)
        for n in [3, 4] {
            let page = try XCTUnwrap(fixture.document.page(at: n))
            let parsed = try XCTUnwrap(view.mathPages.forInteraction(page))
            let last = try XCTUnwrap(parsed.layout.lines.flatMap(\.runs).first { $0.tex != nil })
            let end = CGPoint(x: last.bounds.maxX + 1, y: last.bounds.midY)
            let selection = try XCTUnwrap(view.geometricSelection(from: (fixture.page, start), to: (page, end)))
            view.currentSelection = selection
            XCTAssertEqual(selection.pages.map(fixture.document.index(for:)), Array(0...n))
            let copy = await view.mathPages.copy(selection, in: fixture.document)
            XCTAssertEqual(copy?.recognized, n + 1)
            XCTAssertTrue(copy?.text.contains("$$E = mc^2$$") == true)
            XCTAssertTrue(copy?.text.hasSuffix("$$" + (last.tex ?? "") + "$$") == true)
            let height = try XCTUnwrap(view.selectionOverlay?.frame.height)
            XCTAssertGreaterThan(height, 0)
            XCTAssertLessThan(height, try XCTUnwrap(view.documentView?.bounds.height) / 2)
        }
    }

    @MainActor
    struct Fixture {
        let window: NSWindow
        let view: ReaderPDFView
        let document: PDFDocument
        let page: PDFPage

        init(_ document: PDFDocument, page index: Int = 0, rotation: Int = 0) throws {
            _ = NSApplication.shared
            self.document = document
            page = try XCTUnwrap(document.page(at: index))
            page.rotation = rotation
            window = NSWindow(contentRect: NSRect(x: -2000, y: -1500, width: 860, height: 680),
                              styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view = ReaderPDFView(frame: window.contentView!.bounds)
            view.wantsLayer = true
            window.contentView = view
            view.displayMode = .singlePage
            view.setReaderDocument(document)
            view.scaleFactor = 1.2
            view.go(to: page)
            window.orderBack(nil)
            view.layoutDocumentView()
            view.layoutSubtreeIfNeeded()
        }

        func formula() throws -> MathPage.Run {
            try XCTUnwrap(view.mathPages.forInteraction(page)?.layout.lines.flatMap(\.runs).first { $0.tex != nil })
        }

        func gesture(from start: CGPoint, to end: CGPoint? = nil, clicks: Int = 1, shift: Bool = false) throws {
            func event(_ type: NSEvent.EventType, at point: CGPoint, _ n: Int) throws -> NSEvent {
                let local = view.convert(point, from: page)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(local, to: nil),
                    modifierFlags: shift ? [.shift] : [], timestamp: Double(n) / 60, windowNumber: window.windowNumber,
                    context: nil, eventNumber: n, clickCount: clicks, pressure: 1))
            }
            NSApp.postEvent(try event(.leftMouseUp, at: end ?? start, 3), atStart: true)
            if let end { NSApp.postEvent(try event(.leftMouseDragged, at: end, 2), atStart: true) }
            NSApp.postEvent(try event(.leftMouseDown, at: start, 1), atStart: true)
            while let next = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp],
                                             until: .now, inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
                if next.type == .leftMouseUp { break }
            }
        }
    }
}
