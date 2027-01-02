import Foundation
import XCTest
@testable import SereinEPUB

final class EPUBChapterTests: XCTestCase {
    private let path = "OEBPS/Text/一.xhtml"

    private func parse(_ body: String) throws -> EPUBChapter {
        let xml = """
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Hidden</title></head>
          <body>
            \(body)
          </body>
        </html>
        """
        return try EPUBChapter.parse(Data(xml.utf8), at: path)
    }

    func testNestedMarkupUsesTheRenderedUTF16TextForEveryRangeAndLink() throws {
        let chapter = try parse("""
        <h1 id="top">书 📖</h1><a name="start"></a>
        <p>　　甲<em>乙<strong>丙</strong></em>丁<a href="#注"><sup>1</sup></a>。</p>
        <aside id="注"><p>释义 <a href="two.xhtml#foo%20bar">继续</a></p></aside>
        """)
        XCTAssertEqual(chapter.text, "书 📖\n　　甲乙丙丁1。\n释义 继续")
        let text = chapter.text as NSString
        XCTAssertEqual(chapter.anchors["top"], 0)
        XCTAssertEqual(chapter.anchors["start"], text.range(of: "　　").location)
        XCTAssertEqual(chapter.anchors["注"], text.range(of: "释义").location)
        XCTAssertEqual(chapter.runs.map { text.substring(with: $0.range) }, ["书 📖", "乙", "丙", "1", "继续"])
        XCTAssertEqual(chapter.runs.map(\.style), [.h1, .italic, [.italic, .bold], .superscript, []])
        XCTAssertEqual(chapter.runs.compactMap(\.link), [
            EPUBTarget(path: path, fragment: "注"),
            EPUBTarget(path: "OEBPS/Text/two.xhtml", fragment: "foo bar")
        ])
    }

    func testImagePlaceholdersIncludeSVGWrappersAndKeepFollowingOffsets() throws {
        let chapter = try parse("""
        <div><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink">
          <title>Cover</title><image xlink:href="../Images/cover%201.jpg" />
        </svg></div><p>上<img src="pic.png"/><img src="pic.png"/><span id="label">下</span></p>
        """)
        XCTAssertEqual(chapter.text, "\u{FFFC}\n上\u{FFFC}\u{FFFC}下")
        XCTAssertEqual(chapter.runs.compactMap { $0.image?.path },
                       ["OEBPS/Images/cover 1.jpg", "OEBPS/Text/pic.png", "OEBPS/Text/pic.png"])
        XCTAssertEqual(chapter.runs.map(\.range.length), [1, 1, 1])
        XCTAssertEqual(chapter.anchors["label"], 5)
    }

    func testEntityHandlingWhitespaceListsAndCode() throws {
        let chapter = try parse("""
        <p>  Hello  <span>  world</span>&nbsp;&mdash; &amp; &eacute;&#xA0;文<br/>字 </p>
        <ol start="3"><li><p>Three</p></li><li>Four<ul><li>Sub</li></ul></li></ol>
        <pre>  if x &lt; 2:\n    <![CDATA[&nbsp;]]></pre>
        """)
        XCTAssertEqual(chapter.text, "Hello world\u{A0}— & é\u{A0}文\n字\n3. Three\n4. Four\n• Sub\n  if x < 2:\n    &nbsp;")
        XCTAssertEqual(chapter.runs.count, 1)
        XCTAssertEqual(chapter.runs.first?.style, [.preformatted, .code])
    }

    func testSVGImagesUseLocalHrefRegardlessOfTheXLinkPrefix() throws {
        let chapter = try parse("""
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xl="http://www.w3.org/1999/xlink">
          <image xl:href="cover.png"/><image href="next.png"/><image xl:href="https://example.org/remote.png"/>
        </svg>
        """)
        XCTAssertEqual(chapter.runs.compactMap { $0.image?.path }, ["OEBPS/Text/cover.png", "OEBPS/Text/next.png"])
    }

    func testUTF16EntitiesPreserveWhitespaceOffsetsAndCDATA() throws {
        let body = "<html><body><p>甲&nbsp;乙&mdash;📖</p><p id=\"a\"><![CDATA[&nbsp;]]></p></body></html>"
        for (encoding, name) in [(String.Encoding.utf16, "UTF-16"), (.utf16BigEndian, "UTF-16BE"),
                                 (.utf16LittleEndian, "UTF-16LE")] {
            let xml = "<?xml version=\"1.0\" encoding=\"\(name)\"?>" + body
            let data = try XCTUnwrap(xml.data(using: encoding))
            let chapter = try EPUBChapter.parse(data, at: path)
            XCTAssertEqual(chapter.text, "甲\u{A0}乙—📖\n&nbsp;")
            XCTAssertEqual(chapter.anchors["a"], 7)
            XCTAssertEqual(try EPUBChapter.parse(data, at: path, includeFormatting: false).text, chapter.text)
        }
    }

    func testFigureCaptionStartsBelowTheImageWithoutBreakingInlineIcons() throws {
        let chapter = try parse("""
        <div role="figure"><img src="a.jpg"/><span id="caption">Caption</span></div>
        <p>Before<img src="icon.png"/>after</p>
        """)
        XCTAssertEqual(chapter.text, "\u{FFFC}\nCaption\nBefore\u{FFFC}after")
        XCTAssertEqual(chapter.anchors["caption"], 2)
        XCTAssertEqual(chapter.runs[1].style, .center)
    }

    func testSourceLineWrapsRespectIdeographsExplicitSpacesAndParagraphs() throws {
        let chapter = try parse("""
        <p>窗前明
        <em id="moon">月</em>光
        ，疑 是</p>
        <p>地上&#10;霜。New
        line <br/>next.</p>
        """)
        XCTAssertEqual(chapter.text, "窗前明月光，疑 是\n地上霜。New line\nnext.")
        XCTAssertEqual(chapter.anchors["moon"], 3)
        XCTAssertEqual(chapter.runs.first?.range, NSRange(location: 3, length: 1))
    }

    func testStylesScriptsAndLinksStayLocal() throws {
        let chapter = try parse("""
        <script>script()</script><style>p {color:red}</style><p hidden="">hidden</p>
        <p style="text-align:center"><span style="font-weight:700;">字</span></p>
        <p><span style="display:none !important">hidden</span><ruby>漢<rt>hàn</rt></ruby></p>
        <p><a href="https://example.com">外链</a><img src="file:///etc/hosts"/><img src=""/></p>
        """)
        XCTAssertEqual(chapter.text, "字\n漢\n外链")
        XCTAssertEqual(chapter.runs.map(\.style), [[.center, .bold]])
    }

    func testSearchKeepsReadingOffsetsWithoutBuildingStyleOrAnchorStorage() throws {
        let xml = Data("""
            <html><body><h1 id="one">🎐</h1><p>前<img src="cover.jpg"/></p>
            <p style="display:none">hidden</p><ul><li><a href="#one">A &amp; B</a></li></ul>
            <pre>  code\n    text</pre><p>后</p></body></html>
            """.utf8)
        let rendered = try EPUBChapter.parse(xml, at: path)
        let search = try EPUBChapter.parse(xml, at: path, includeFormatting: false)
        XCTAssertEqual(search.text, rendered.text)
        XCTAssertTrue(search.runs.isEmpty)
        XCTAssertTrue(search.anchors.isEmpty)
        let link = try XCTUnwrap(rendered.runs.first { $0.link != nil })
        XCTAssertEqual((search.text as NSString).substring(with: link.range), "A & B")
    }

    func testRejectsMalformedChaptersCustomEntitiesAndExcessiveNesting() {
        XCTAssertThrowsError(try parse("<p>missing close tag"))
        XCTAssertThrowsError(try EPUBChapter.parse(Data("<html/>".utf8), at: path))
        let xml = #"<!DOCTYPE html [<!ENTITY payload "secret">]><html><body>&payload;</body></html>"#
        XCTAssertThrowsError(try EPUBChapter.parse(Data(xml.utf8), at: path))
        let nested = String(repeating: "<div>", count: 150) + String(repeating: "</div>", count: 150)
        XCTAssertThrowsError(try parse(nested)) { error in
            XCTAssertEqual(error as? EPUBBookError, .resourceTooLarge)
        }
    }
}
