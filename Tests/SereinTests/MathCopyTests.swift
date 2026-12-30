import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class MathCopyTests: XCTestCase {
    func testTextglidePrintedExamplesViaPDFKitRanges() async throws {
        let document = try MathFixtures.document()
        let cache = MathPageCache()
        let expected = [
            "Here we write $x_i^2$ in the middle of a sentence.",
            "$$E = mc^2$$",
            #"$\frac{x + 1}{y - 1}$"#,
            #"$$\frac{\frac{a}{b}}{\frac{c}{d}}$$"#,
            #"$$\sqrt{\frac{a}{b}}$$"#,
            #"$$\sqrt{\sum_{i = 1}^{n}(x_i - \bar{x})^2}$$"#,
            #"$\int_0^1f(x)dx$"#,
            #"$$\int_{-\infty}^{\infty}e^{-x^2}\,dx = \sqrt{\pi}$$"#,
            #"$$\left\{\frac{a}{b}, c\right\}$$"#,
            #"$$\begin{pmatrix} a & b \\ c & d \end{pmatrix}$$"#,
            #"\vdots & \vdots & \ddots & \vdots"#,
            #"\begin{bmatrix} \frac{\partial f_1}{\partial x_1}"#,
            #"$$\begin{aligned} a &= b + c \\ &= d + e \end{aligned}$$"#,
            #"\sigma^2 &= \frac{1}{n}\sum_{i = 1}^{n}(x_i - \mu)^2"#,
            #"$N_{\mathrm{eff}}$"#,
            "• First point of the list, with a dash — like this one.",
            "Section 3.2 lists the A–Z of names",
            #"$\frac{x + 1}{y - 1}$"#,
            #"$$\begin{pmatrix} a & b \\ c & d \end{pmatrix}$$"#,
            "$x_i^2$",
            #"\int_{-\infty}^{\infty}e^{-x^2}"#,
            #"$$\sqrt{\frac{a}{b}}$$"#,
            #"\begin{array}{c|cccc}"#,
            #"\middle|X_t = x\right]"#,
            #"\min_{\mu_1, \dots, \mu_K}\sum_{k = 1}^{K}\sum_{i \in C_k}"#,
        ]
        XCTAssertEqual(expected.count, document.pageCount)
        for (i, pattern) in expected.enumerated() {
            let page = try XCTUnwrap(document.page(at: i))
            let selection = try MathFixtures.whole(page)
            let value = await cache.copy(selection, in: document)
            let copy = try XCTUnwrap(value)
            XCTAssertTrue(copy.text.contains(pattern), "Page \(i + 1) produced \(copy.text)")
            XCTAssertEqual(copy.preserved, 0)
            let again = await cache.copy(selection, in: document)
            XCTAssertEqual(again?.text, copy.text)
        }
        XCTAssertNil(cache.cached(try XCTUnwrap(document.page(at: 0))))
    }

    func testTaggedWordAndLuaLaTeXPreferMathML() async throws {
        let cache = MathPageCache()
        for file in ["word", "lua"] {
            let document = try MathFixtures.document(file)
            let page = try XCTUnwrap(document.page(at: 0))
            let result = await cache.copy(try MathFixtures.whole(page), in: document)
            XCTAssertEqual(result?.text, #"The slope is $\frac{dy}{dx}$ at every point of the curve."#)
            XCTAssertTrue(cache.cached(page)?.layout.lines.first?.runs.contains(where: \.semantic) == true)
        }
    }

    func testActualTextDoesNotPassThroughTeXPrimitivesOrMalformedXML() throws {
        func formula(_ text: String) -> String? { PDFMathTag(glyphs: [0], source: text).formula()?.tex }
        XCTAssertEqual(formula(#"\(\frac{p}{q}\)"#), #"\frac{p}{q}"#)
        let matrix = #"\begin{bmatrix}a&b\\c&\sqrt{d}\end{bmatrix}"#
        XCTAssertEqual(formula("$$" + matrix + "$$"), matrix)
        XCTAssertNil(formula(#"$\begin{matrix}a&b\end{aligned}$"#))
        XCTAssertNil(formula(#"$\begin{document}a\end{document}$"#))
        XCTAssertNil(formula(#"$\begin{matrix}a&\input{b}\end{matrix}$"#))
        XCTAssertNil(formula(#"$\end{matrix}$"#))
        XCTAssertNil(formula("$\\\u{301}input{bad}$"))
        XCTAssertEqual(formula("<math><mtext>5% &amp; 7%</mtext></math>"), #"\text{5\% \& 7\%}"#)
        XCTAssertNil(formula(#"$\input{a.tex}$"#))
        XCTAssertNil(formula(#"$\alpha{q$"#))
        XCTAssertNil(formula(#"$\frac{a}$"#))
        XCTAssertNil(formula(#"$a_{\hat}$"#))
        XCTAssertNil(formula(#"$\left(x+1)$"#))
        XCTAssertNil(formula(#"$\begin{matrix}\frac{1}&2\end{matrix}$"#))
        XCTAssertEqual(formula(#"$\left\{\frac12,x_i^k\right\}$"#), #"\left\{\frac12,x_i^k\right\}"#)
        XCTAssertNil(formula("<!DOCTYPE math [<!ENTITY x 'bad'>]><math><mi>&x;</mi></math>"))
        XCTAssertNil(formula("<math><mfrac><mi>x</mi></mfrac></math>"))
        XCTAssertNil(formula("<math><merror>unreadable</merror></math>"))
        XCTAssertEqual(formula("<math><msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup></math>"), "x_i^2")
    }

    func testAnnotatedContentMathMLRequiresAnUnambiguousTeXSource() {
        func read(_ tex: String, primary: String = "<apply><divide/><ci>x</ci><ci>y</ci></apply>") -> MathML.Formula? {
            MathML.read("""
                <math display="block"><semantics>\(primary)
                  <annotation encoding="application/x-tex">\(tex)</annotation>
                </semantics></math>
                """)
        }
        XCTAssertEqual(read(#"\frac{x}{y}"#)?.tex, #"\frac{x}{y}"#)
        XCTAssertEqual(read(#"\frac{x}{y}"#)?.display, true)
        XCTAssertEqual(read("y", primary: "<mi>x</mi>")?.tex, "x")
        XCTAssertNil(read(#"\input{file}"#))
        XCTAssertNil(read(#"x</annotation><annotation encoding="application/x-tex">y"#))
        XCTAssertNil(PDFMathTag(glyphs: [1], source: #"\frac{x}{y}"#).formula())
    }

    func testToUnicodeRangesArraysLigaturesAndSupplementaryPlane() {
        let map = MathUnicodeMap(Data("""
            2 beginbfchar <01> <D835DC65> <02> <00660069> endbfchar
            2 beginbfrange <10> <12> <03B1> <20> <21> [<2211> <221A>] endbfrange
            """.utf8))
        XCTAssertEqual(map.characters, [1: "𝑥", 2: "fi", 16: "α", 17: "β", 18: "γ", 32: "∑", 33: "√"])
    }

    func testDoubledSurrogatePairsRequireConsistentEvidenceAcrossTheMathFont() {
        let map = MathUnicodeMap(Data("""
            3 beginbfchar <10> <D835DC65D835DC65> <11> <D835DC94D835DC94> <12> <00660066> endbfchar
            """.utf8))
        let font = MathFont(name: "ABCDEF+CambriaMath", unicode: map.characters)
        let x = font.decode(code: 16, unicode: map.characters[16], width: 0.53)
        XCTAssertEqual(x.char, "x")
        XCTAssertEqual(x.alphabet, .italic)
        XCTAssertEqual(x.text, "𝑥𝑥")
        let s = font.decode(code: 17, unicode: map.characters[17], width: 0.5)
        XCTAssertEqual(s.char, "s")
        XCTAssertEqual(s.alphabet, .boldItalic)
        XCTAssertEqual(font.decode(code: 18, unicode: map.characters[18], width: 0.6).char, "ff")
        let mixed = MathFont(name: "CambriaMath", unicode: [1: "𝑥𝑥", 2: "𝒔𝒔", 3: "𝑧"])
        let uncertain = mixed.decode(code: 1, unicode: "𝑥𝑥", width: 1)
        XCTAssertEqual(uncertain.char, "𝑥𝑥")
        let box = MathBox(char: uncertain.char, bounds: CGRect(x: 5, y: 5, width: 12, height: 10), size: 12, y: 5)
        XCTAssertThrowsError(try MathWriter.write([MathElement(box)]))
    }

    func testDistillerSubsetsUseGlyphNamesBeforeOpaqueCharacterCodes() {
        let symbols = MathFont(name: "FLENKE+LtcllbAdvP4C4E74")
        XCTAssertEqual(symbols.decode(code: 188, unicode: "¼", width: 0.78).char, "=")
        XCTAssertEqual(symbols.decode(code: 2, unicode: nil, width: 0.4, glyphName: "C138").char, "]")
        XCTAssertEqual(symbols.decode(code: 2, unicode: nil, width: 0.4, glyphName: "C15").char, "•")
        XCTAssertEqual(symbols.decode(code: 2, unicode: nil, width: 0.4).char, "")
        XCTAssertEqual(MathFont(name: "Times-Roman").decode(code: 188, unicode: "¼", width: 0.5).char, "¼")
        let large = MathFont(name: "GCNNPE+MrhmppMTEX")
        let sum = large.decode(code: 2, unicode: nil, width: 1.44, glyphName: "summationdisplay")
        XCTAssertEqual(sum.char, "∑")
        XCTAssertTrue(sum.centered)
        let face = MathFont(name: "ABCDEF+XvgsvjAdvP4C4E46")
        XCTAssertEqual(face.decode(code: 1, unicode: nil, width: 0.58, glyphName: "C8").char, "{")
        XCTAssertEqual(face.decode(code: 1, unicode: nil, width: 0.58, glyphName: "C16").char, "(")
    }

    func testActualTextMarkedContentUsesTheSuppliedFormula() async throws {
        let document = try MathFixtures.page(#"""
            BT /F 12 Tf 1 0 0 1 45 300 Tm (The ratio is ) Tj
            /Span << /ActualText ($\\frac{a}{b}$) >> BDC (a/b) Tj EMC
            ( here.) Tj ET
            """#)
        let page = try XCTUnwrap(document.page(at: 0))
        let result = await MathPageCache().copy(try MathFixtures.whole(page), in: document)
        XCTAssertEqual(result?.text, #"The ratio is $\frac{a}{b}$ here."#)
    }

    func testFontTablesAreSpecificToTheOriginalEncoding() {
        let examples: [(String, Int, String, String, MathAlphabet)] = [
            ("ABCDEF+CMSY10", 0x36, "6", "\u{0338}", .roman),
            ("Cmsy10", 0xa1, "¡", "−", .roman),
            ("LMMathSymbols10-Regular", 0x37, "7", "↦", .roman),
            ("AMWSTA+LMRomanDemi10-Regular-Identity-H", 0x78, "x", "x", .bold),
            ("LMRomanDemi10-Oblique", 0x78, "x", "x", .boldItalic),
            ("CMSY10", 0x41, "A", "A", .calligraphic),
            ("CMMI10", 0x64, "d", "d", .italic),
            ("MSBM10", 0x52, "R", "R", .doubleStruck),
            ("Fourier-Math-Letters-Italic", 0xb2, "ǫ", "ϵ", .italic),
            ("Fourier-Math-Extension", 0xb5, "(", "(", .roman),
            ("NimbusRomNo9L-MediItal", 0x78, "x", "x", .boldItalic),
            ("StandardSymL-Slant_167", 0x6a, "ϕ", "φ", .italic),
            ("LibertineMathMI", 0x30, "𝑎", "a", .italic),
            ("HNNNJW+LinLibertineTZ", 0x5a, "Z", "Z", .bold),
            ("LinLibertineTZI", 0x58, "X", "X", .boldItalic),
            ("txexas", 0x20, " ", "⎯", .roman),
            ("txexs", 0x20, " ", "(", .roman),
            ("esint10", 0x02, "ˆ", "∫", .roman),
            ("TeX-matha10", 0xa5, "ě", "≥", .roman),
            ("TeX-mathb10", 0x72, "r", "⌈", .roman),
            ("TeX-mathx10", 0xb8, "ÿ", "∑", .roman),
            ("stmary10", 0x4a, "J", "", .roman),
            ("MnSymbol10", 0x12, "≤", "≤", .roman),
        ]
        for (name, code, raw, expected, style) in examples {
            let glyph = MathFont(name: name).decode(code: code, unicode: raw, width: 0.5)
            XCTAssertEqual(glyph.char, expected, name)
            XCTAssertEqual(glyph.alphabet, style, name)
        }
    }

    func testCloseTitleAndBylineStaySeparateAndPlainCopyKeepsPunctuation() async throws {
        let document = try MathFixtures.page("""
            BT /F 24 Tf 1 0 0 1 211 310 Tm (Signal Analysis) Tj
            /F 11 Tf 1 0 0 1 95 298 Tm (Robin Brown, Alex Wang, Jamie Hill, Taylor Lee, and Mina Lee) Tj
            1 0 0 1 95 280 Tm (Version 3.2, 2025-03-01. Price $5.00. See Fig. 2.) Tj ET
            """)
        let page = try XCTUnwrap(document.page(at: 0))
        let cache = MathPageCache()
        let whole = try MathFixtures.whole(page)
        let copy = await cache.copy(whole, in: document)
        XCTAssertEqual(copy?.recognized, 0)
        XCTAssertEqual(copy?.text, whole.string)
        let layout = try XCTUnwrap(cache.cached(page)?.layout)
        XCTAssertEqual(layout.lines.count, 3)
        XCTAssertFalse(layout.improvesSelection)
    }

    func testUprightTeXSubsetInTimesDoesNotTurnAffiliationsIntoEquations() throws {
        let document = try MathFixtures.page("""
            BT /M 8 Tf 1 0 0 1 70 334 Tm (1) Tj
            /T 12 Tf 1 0 0 1 74.5 330 Tm (Institute for Signal Processing) Tj
            1 0 0 1 70 299 Tm (A reference signal was recorded at the beginning of each trial.) Tj
            1 0 0 1 70 284 Tm (The estimate converges to ) Tj /M 12 Tf (1) Tj /T 12 Tf ( as the number of samples grows.) Tj ET
            """, fonts: """
            /T << /Type /Font /Subtype /Type1 /BaseFont /Times-Roman >>
            /M << /Type /Font /Subtype /Type1 /BaseFont /CMR10 /FirstChar 49 /LastChar 49 /Widths [500] >>
            """)
        let page = try XCTUnwrap(document.page(at: 0))
        let layout = try XCTUnwrap(MathPageCache().layoutForHitTesting(page))
        XCTAssertNil(layout.formula(at: CGPoint(x: 72, y: 337)))
        let copy = layout.copy()
        XCTAssertEqual(copy.recognized, 1)
        XCTAssertTrue(copy.text.contains("converges to $1$ as the number"), copy.text)
    }

    func testCopyPartOfDisplayAndCutThroughFraction() async throws {
        let document = try MathFixtures.document()
        let cache = MathPageCache()
        let display = try XCTUnwrap(document.page(at: 1))
        let equation = try XCTUnwrap(cache.forInteraction(display))
        let run = try XCTUnwrap(equation.layout.lines.flatMap(\.runs).first { $0.display })
        for (i, result) in [(2, "$$mc^2$$"), (3, "$$c^2$$")] {
            let ids = run.rows[0].dropFirst(i).flatMap(\.ids)
            let selection = try XCTUnwrap(equation.index.selection(for: IndexSet(ids), on: display))
            let copied = await cache.copy(selection, in: document)
            XCTAssertEqual(copied?.text, result)
        }
        let fraction = try XCTUnwrap(document.page(at: 2))
        let parsed = try XCTUnwrap(cache.forInteraction(fraction))
        let formula = try XCTUnwrap(parsed.layout.lines.flatMap(\.runs).first { $0.tex != nil })
        let rows = try XCTUnwrap(formula.rows.first?.first?.rows)
        XCTAssertEqual(rows.count, 2)
        for (count, result) in [(1, "$x$"), (2, "$x+$")] {
            let ids = rows[0].prefix(count).flatMap(\.ids)
            let selection = try XCTUnwrap(parsed.index.selection(for: IndexSet(ids), on: fraction))
            let copied = await cache.copy(selection, in: document)
            XCTAssertEqual(copied?.text, result)
        }
        let ids = rows[0].flatMap(\.ids) + rows[1][0].ids
        let selection = try XCTUnwrap(parsed.index.selection(for: IndexSet(ids), on: fraction))
        let cut = await cache.copy(selection, in: document)
        XCTAssertEqual(cut?.preserved, 1)
        XCTAssertEqual(cut?.recognized, 0)
        XCTAssertEqual(cut?.text, selection.string)
    }

    func testUnicodeScriptsAndChineseTextDoNotRequireATeXFont() async throws {
        let document = try TestPDFFixtures.makeSearchableDocument(text: "结果为 x² + y₂ = 5，结束。")
        let page = try XCTUnwrap(document.page(at: 0))
        let result = await MathPageCache().copy(try MathFixtures.whole(page), in: document)
        let text = try XCTUnwrap(result?.text)
        XCTAssertEqual(result?.recognized, 1, text)
        XCTAssertTrue(text.hasPrefix("结果为") && text.hasSuffix("，结束。"), text)
        XCTAssertTrue(text.contains("^2") && text.contains("_2") && text.contains("= 5"), text)
    }

    func testRuledTablePreservesRowsAndKeepsFormulasInTheirCells() async throws {
        let content = """
            230 190 0.5 115 re f 360 190 0.5 115 re f
            65 276 425 0.5 re f 65 193 425 0.5 re f
            BT /F 12 Tf
            1 0 0 1 75 282 Tm (Method) Tj 1 0 0 1 260 282 Tm (Variable) Tj 1 0 0 1 380 282 Tm (Score) Tj
            1 0 0 1 75 250 Tm (First) Tj 1 0 0 1 260 250 Tm (x = 2) Tj 1 0 0 1 380 250 Tm (10) Tj
            1 0 0 1 75 220 Tm (Second) Tj 1 0 0 1 260 220 Tm (y = 4) Tj 1 0 0 1 380 220 Tm (20) Tj
            ET
            """
        let document = try MathFixtures.page(content)
        let page = try XCTUnwrap(document.page(at: 0))
        let result = await MathPageCache().copy(try MathFixtures.whole(page), in: document)
        let text = try XCTUnwrap(result?.text)
        XCTAssertTrue(text.hasPrefix("| Method | Variable | Score |\n| --- | --- | --- |"), text)
        XCTAssertTrue(text.contains(#"\mathsf{2}$ | 10 |"# + "\n| Second | $"), text)
        XCTAssertTrue(text.hasSuffix(#"\mathsf{4}$ | 20 |"#), text)
    }

    func testTheoremBackgroundIsDistinctFromALaterFillOrStrikeThrough() async throws {
        let text = "BT /F 12 Tf 1 0 0 1 155 220 Tm (x = 2) Tj ET"
        let background = "q 0.92 g 120 210 m 120 240 l 220 240 l 220 210 l h f Q"
        for (drawing, expected) in [
            ("\(background) \(text)", 1),
            ("q 0.95 g 120 210 100 30 re f Q \(text)", 1),
            ("\(text) \(background)", 0),
            ("\(text) 153 223 m 185 223 l S", 0),
        ] {
            let document = try MathFixtures.page(drawing)
            let page = try XCTUnwrap(document.page(at: 0))
            let raw = try MathFixtures.whole(page)
            let copy = await MathPageCache().copy(raw, in: document)
            XCTAssertEqual(copy?.recognized, expected, drawing)
            if expected == 0 {
                XCTAssertEqual(copy?.text, raw.string)
                XCTAssertEqual(copy?.preserved, 1)
            }
        }
    }

    func testDashedFigureDoesNotDeferTheFirstSelectionOfAnUnrelatedFormula() throws {
        for count in [400, 9_000] {
            let dashes = (0..<count).map { i in "\(45 + (i % 80) * 6) \(40 + i / 80) 3 0.4 re f" }
            let document = try MathFixtures.page(dashes.joined(separator: "\n") +
                "\nBT /F 12 Tf 1 0 0 1 155 220 Tm (x = 2) Tj ET")
            let page = try XCTUnwrap(document.page(at: 0))
            let parsed = try XCTUnwrap(MathPageCache().forInteraction(page))
            XCTAssertNotNil(parsed.layout.formula(at: CGPoint(x: 157, y: 223)))
        }
    }

    func testScatterPlotCanChangeMarkerAfterTheFirstSeriesIsCompacted() throws {
        let points = (0..<1_800).map { i in
            "q 1 0 0 1 \(40 + (i % 160) * 3) \(45 + (i / 160) * 3) cm /\(i < 600 ? "A" : "B") Do Q"
        }
        let pageText = points.joined(separator: "\n") + "\nBT /F 12 Tf 50 200 Td (x = 3) Tj ET"
        func marker(_ size: Int) -> String {
            let body = "0 0 \(size) \(size) re f"
            return "<< /Type /XObject /Subtype /Form /BBox [-1 -1 4 4] /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let data = TestPDFFixtures.pdfData(objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /MediaBox [0 0 600 400] /Parent 2 0 R /Resources << /Font << /F 4 0 R >> " +
                "/XObject << /A 6 0 R /B 7 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length \(pageText.utf8.count) >>\nstream\n\(pageText)\nendstream",
            marker(1), marker(2),
        ])
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let parsed = try XCTUnwrap(MathPageCache().forInteraction(page))
        XCTAssertNotNil(parsed.layout.formula(at: CGPoint(x: 52, y: 204)))
    }

    func testCrossPageCopyAndDocumentIdentity() async throws {
        let document = try MathFixtures.document()
        let first = try XCTUnwrap(document.page(at: 0)), second = try XCTUnwrap(document.page(at: 1))
        let selection = try MathFixtures.whole(first)
        selection.add(try MathFixtures.whole(second))
        let cache = MathPageCache()
        let result = await cache.copy(selection, in: document)
        XCTAssertEqual(result?.recognized, 2)
        XCTAssertTrue(result?.text.contains("sentence.\n\nSome words") == true)
        XCTAssertTrue(result?.text.contains("$$E = mc^2$$") == true)
        let foreign = await cache.copy(selection, in: try MathFixtures.document())
        XCTAssertNil(foreign)
        cache.invalidate(document)
        XCTAssertNil(cache.cached(first))
        XCTAssertNil(cache.cached(second))
    }

    func testCurrencyAcrossPagesOnlyEscapesWhenMixedWithFormulaDelimiters() async throws {
        let document = try MathFixtures.page("BT /F 12 Tf 1 0 0 1 55 260 Tm (Price $5.) Tj ET")
        let middle = try MathFixtures.document()
        let last = try MathFixtures.page("BT /F 12 Tf 1 0 0 1 55 260 Tm (Refund $2.) Tj ET")
        document.insert(try XCTUnwrap(middle.page(at: 0)?.copy() as? PDFPage), at: 1)
        document.insert(try XCTUnwrap(last.page(at: 0)?.copy() as? PDFPage), at: 2)
        let cache = MathPageCache()
        let selection = try MathFixtures.whole(XCTUnwrap(document.page(at: 0)))
        let plain = await cache.copy(selection, in: document)
        XCTAssertEqual(plain?.text, "Price $5.")
        selection.add(try MathFixtures.whole(XCTUnwrap(document.page(at: 1))))
        selection.add(try MathFixtures.whole(XCTUnwrap(document.page(at: 2))))
        let result = await cache.copy(selection, in: document)
        XCTAssertEqual(result?.text, "Price \\$5.\n\nHere we write $x_i^2$ in the middle of a sentence.\n\nRefund \\$2.")
    }

    func testCancellationStaleClipboardAndSuccessfulPaste() async throws {
        let document = try MathFixtures.document()
        let page = try XCTUnwrap(document.page(at: 0))
        let view = ReaderPDFView()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        view.setReaderDocument(document)
        view.currentSelection = try MathFixtures.whole(page)
        view.copyAsLaTeX(to: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("Newer copy", forType: .string)
        await view.mathCopyTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "Newer copy")
        view.copyAsLaTeX(to: pasteboard)
        let pending = view.mathCopyTask
        view.setReaderDocument(nil)
        await pending?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "Newer copy")
        view.setReaderDocument(document)
        view.copyAsLaTeX(try MathFixtures.whole(page), to: pasteboard)
        await view.mathCopyTask?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "Here we write $x_i^2$ in the middle of a sentence.")
    }

    func testHitTestingDefersTextIndexUntilSelectionOrCopy() async throws {
        let document = try MathFixtures.document()
        let cache = MathPageCache()
        let page = try XCTUnwrap(document.page(at: 1))
        XCTAssertTrue(try XCTUnwrap(cache.layoutForHitTesting(page)).improvesSelection)
        XCTAssertNil(cache.cached(page))
        let result = await cache.copy(try MathFixtures.whole(page), in: document)
        XCTAssertEqual(result?.text, "Some words come before the formula:\n\n$$E = mc^2$$\n\nand some words come after it.")
        XCTAssertNotNil(cache.cached(page))
        let other = try XCTUnwrap(document.page(at: 2))
        XCTAssertNotNil(cache.layoutForHitTesting(other))
        XCTAssertNil(cache.cached(other))
        XCTAssertNotNil(cache.forInteraction(other))
        XCTAssertNotNil(cache.cached(other))
    }

    func testSplitUsesOwnerCacheAndPageChangesPurgeIt() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("comparison.pdf")
        try FileManager.default.copyItem(at: MathFixtures.url(), to: url)
        let id = try store.open(documentAt: url).id
        let document = try store.pdfDocument(for: id)
        let first = try XCTUnwrap(document.page(at: 0))
        _ = store.mathPages.forInteraction(first)
        let window = store.defaultWindowID
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: window))
        let comparison = try XCTUnwrap(store.displayedSessionID(for: pane, in: window))
        XCTAssertTrue(try store.pdfDocument(for: comparison) === document)
        XCTAssertNotNil(store.mathPages.cached(first))
        try store.editPages(.rotate([1], clockwise: true), for: comparison)
        XCTAssertNil(store.mathPages.cached(first))
        _ = store.mathPages.forInteraction(first)
        XCTAssertTrue(store.undoLastHighlight(for: id))
        XCTAssertNil(store.mathPages.cached(first))
        _ = store.mathPages.forInteraction(first)
        XCTAssertTrue(store.closePane(pane, in: window))
        XCTAssertNotNil(store.mathPages.cached(first))
        store.close(sessionID: id)
        XCTAssertNil(store.mathPages.cached(first))
    }

    func testNewerCopyWinsAcrossPanes() async throws {
        let document = try MathFixtures.document()
        let first = ReaderPDFView(), second = ReaderPDFView()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        second.mathPages = first.mathPages
        for view in [first, second] { view.setReaderDocument(document) }
        first.copyAsLaTeX(try MathFixtures.whole(XCTUnwrap(document.page(at: 0))), to: board)
        second.copyAsLaTeX(try MathFixtures.whole(XCTUnwrap(document.page(at: 1))), to: board)
        await first.mathCopyTask?.value
        await second.mathCopyTask?.value
        XCTAssertTrue(board.string(forType: .string)?.contains("$$E = mc^2$$") == true)
    }

    func testReloadNeverUsesTheOldPageAndCacheDoesNotOwnTheDocument() throws {
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeRootDirectory().appendingPathComponent("reload.pdf")
        try FileManager.default.copyItem(at: MathFixtures.url(), to: url)
        let id = try store.open(documentAt: url).id
        let original = try store.pdfDocument(for: id)
        let page = try XCTUnwrap(original.page(at: 0))
        XCTAssertNotNil(store.mathPages.forInteraction(page))
        try Data(contentsOf: MathFixtures.url("lua")).write(to: url, options: .atomic)
        store.refreshExternallyChangedFile(at: url)
        XCTAssertNil(store.mathPages.cached(page))
        let replacement = try store.pdfDocument(for: id)
        XCTAssertFalse(replacement === original)
        let newPage = try XCTUnwrap(replacement.page(at: 0))
        let parsed = try XCTUnwrap(store.mathPages.forInteraction(newPage))
        XCTAssertTrue(parsed.layout.copy().text.contains(#"\frac{dy}{dx}"#))

        weak var released: PDFDocument?
        try autoreleasepool {
            let transient = try MathFixtures.document()
            released = transient
            _ = store.mathPages.forInteraction(try XCTUnwrap(transient.page(at: 5)))
        }
        XCTAssertNil(released)
    }

    func testPermissionsBlockBothHitTestingAndExplicitCopy() async throws {
        let document = try MathFixtures.document()
        let restricted = try XCTUnwrap(document.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "test-owner", PDFDocumentWriteOption.userPasswordOption: "",
            PDFDocumentWriteOption.accessPermissionsOption: NSNumber(value: 1 << 6),
        ]))
        let locked = try XCTUnwrap(PDFDocument(data: restricted))
        let page = try XCTUnwrap(locked.page(at: 0))
        let selection = try MathFixtures.whole(page)
        let cache = MathPageCache()
        XCTAssertFalse(locked.canCopyContents)
        XCTAssertNil(cache.layoutForHitTesting(page))
        XCTAssertNil(cache.forInteraction(page))
        let result = await cache.copy(selection, in: locked)
        XCTAssertNil(result)
    }
}
