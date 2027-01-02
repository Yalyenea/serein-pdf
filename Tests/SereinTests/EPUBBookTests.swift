import XCTest
@testable import SereinEPUB

final class EPUBBookTests: XCTestCase {
    func testOpeningReadsOnlyMetadataAndNavigationNotChapterBodies() throws {
        let url = try makeEPUB(
            chapters: ["<p>One</p>", "<p>Two</p>"],
            title: "A & B 书名",
            files: ["OEBPS/chapter2.xhtml": Data("corrupt chapter".utf8)]
        )
        let book = try EPUBBook(url: url)
        XCTAssertEqual(book.title, "A & B 书名")
        XCTAssertEqual(book.paths, ["OEBPS/chapter1.xhtml", "OEBPS/chapter2.xhtml"])
        XCTAssertEqual(book.contents.map(\.title), ["Chapter 1", "Chapter 2"])
        XCTAssertEqual(book.index(of: "OEBPS/chapter2.xhtml"), 1)
        XCTAssertNil(book.index(of: "missing.xhtml"))
    }

    func testEPUB3UsesSpineOrderAndNestedTOCWithFragments() throws {
        let opf = """
        <package version="3.0">
          <metadata><dc:title xmlns:dc="http://purl.org/dc/elements/1.1/">Example &amp; Notes</dc:title></metadata>
          <manifest>
            <item id="a" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
            <item id="b" href="../Text/%E6%96%87%20B.xhtml" media-type="application/xhtml+xml"/>
            <item id="toc" href="nav.xhtml" properties="scripted nav" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="b"/><itemref idref="a" linear="no"/></spine>
        </package>
        """
        let nav = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
          <nav epub:type="landmarks"><ol><li><a href="chapter1.xhtml">Cover</a></li></ol></nav>
          <nav epub:type="toc"><ol>
            <li><span>Part&nbsp;I</span><ol>
              <li><a href="../Text/文%20B.xhtml#%E7%AC%AC1">First <b>chapter</b></a></li>
              <li><a href="chapter1.xhtml"><img alt="Endnotes" src="note.png"/></a></li>
            </ol></li>
            <li><a href="https://example.com">External</a></li>
          </ol></nav>
        </body></html>
        """
        let book = try EPUBBook(url: makeEPUB(files: [
            "OEBPS/content.opf": Data(opf.utf8),
            "OEBPS/nav.xhtml": Data(nav.utf8),
            "Text/文 B.xhtml": Data()
        ]))
        XCTAssertEqual(book.title, "Example & Notes")
        XCTAssertEqual(book.paths, ["Text/文 B.xhtml", "OEBPS/chapter1.xhtml"])
        XCTAssertEqual(book.contents.map(\.title), ["Part I"])
        let part = try XCTUnwrap(book.contents.first)
        XCTAssertNil(part.target)
        XCTAssertEqual(part.children.map(\.title), ["First chapter", "Endnotes"])
        XCTAssertEqual(part.children.first?.target, EPUBTarget(path: "Text/文 B.xhtml", fragment: "第1"))
    }

    func testMissingChapterDoesNotPreventReadingTheRestOfTheSpine() throws {
        let package = """
        <package><manifest>
          <item id="a" href="missing.xhtml" media-type="application/xhtml+xml"/>
          <item id="b" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
        </manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>
        """
        let book = try EPUBBook(url: makeEPUB(files: ["OEBPS/content.opf": Data(package.utf8)]))
        XCTAssertThrowsError(try book.chapter(at: 0))
        XCTAssertEqual(try book.chapter(at: 1).text, "Sample")
    }

    func testEPUB2NCXResolvesAgainstNCXFileAndPreservesHierarchy() throws {
        let opf = """
        <package version="2.0">
          <manifest>
            <item id="text" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
            <item id="toc" href="navigation/toc.ncx" media-type="application/x-dtbncx+xml"/>
          </manifest>
          <spine toc="toc"><itemref idref="text"/></spine>
        </package>
        """
        let ncx = """
        <!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">
          <navMap><navPoint><navLabel><text>主章</text></navLabel><content src="../chapter1.xhtml"/>
            <navPoint><navLabel><text>第一节</text></navLabel><content src="../chapter1.xhtml#one"/></navPoint>
          </navPoint></navMap>
        </ncx>
        """
        let book = try EPUBBook(url: makeEPUB(files: [
            "OEBPS/content.opf": Data(opf.utf8),
            "OEBPS/navigation/toc.ncx": Data(ncx.utf8)
        ]))
        let chapter = try XCTUnwrap(book.contents.first)
        XCTAssertEqual(chapter.title, "主章")
        XCTAssertEqual(chapter.children.first?.title, "第一节")
        XCTAssertEqual(chapter.children.first?.target, EPUBTarget(path: "OEBPS/chapter1.xhtml", fragment: "one"))
    }

    func testTargetsStayInsideTheArchiveAndDecodeComponentsExactlyOnce() {
        let path = "OPS/Text/1.xhtml"
        XCTAssertEqual(EPUBTarget.resolve("#note", relativeTo: path), EPUBTarget(path: path, fragment: "note"))
        XCTAssertEqual(
            EPUBTarget.resolve("../art/./%2520%23.png?hint=1", relativeTo: path),
            EPUBTarget(path: "OPS/art/%20#.png")
        )
        for invalid in ["../../../etc", "%2e%2e/../../etc", "//host/x", "file:///tmp/x", "javascript:alert(1)",
                        "/absolute", "art%2Fimage", "art%5Cimage", "%00", "image%"] {
            XCTAssertNil(EPUBTarget.resolve(invalid, relativeTo: path), invalid)
        }
    }

    func testRejectsInternalEntitiesBeforeExpansionIncludingUTF16() throws {
        let xml = #"<!DOCTYPE html [<!ENTITY x "payload"><!ENTITY y "&x;&x;">]><html>&y;</html>"#
        for encoding in [String.Encoding.utf8, .utf16] {
            let data = try XCTUnwrap(xml.data(using: encoding))
            XCTAssertThrowsError(try EPUBXML.parse(data, delegate: EPUBXML())) { error in
                XCTAssertEqual(error as? EPUBBookError, .invalidPackage)
            }
        }
    }

    func testBoundsExpandedPathMemoryAndNestedNavigation() throws {
        let xml = EPUBXML()
        let path = String(repeating: "a", count: 32_768)
        XCTAssertThrowsError(try (0..<513).forEach { _ in
            _ = try xml.resolve("#note", relativeTo: path)
        }) { error in
            XCTAssertEqual(error as? EPUBBookError, .resourceTooLarge)
        }
        let nested = String(repeating: "<ol><li>", count: 65) + String(repeating: "</li></ol>", count: 65)
        let manySiblings = String(repeating: "<li/>", count: 10_001)
        let longTitle = "<li>" + String(repeating: "a", count: 16_385) + "</li>"
        for body in [nested, manySiblings, longTitle] {
            let nav = #"<html><nav role="doc-toc">\#(body)</nav></html>"#
            let url = try makeEPUB(files: ["OEBPS/nav.xhtml": Data(nav.utf8)])
            XCTAssertThrowsError(try EPUBBook(url: url)) { error in
                XCTAssertEqual(error as? EPUBBookError, .resourceTooLarge)
            }
        }
    }

    func testReportsProtectedFixedLayoutAndMissingContent() throws {
        let encrypted = #"<encryption><EncryptedData><EncryptionMethod Algorithm="AES"/></EncryptedData></encryption>"#
        let fixed = #"<package><metadata><meta property="rendition:layout">pre-paginated</meta></metadata></package>"#
        let missing = #"<package><spine><itemref idref="missing"/></spine></package>"#
        let cases: [(String, String, EPUBBookError)] = [
            ("META-INF/encryption.xml", encrypted, .protectedContent),
            ("OEBPS/content.opf", fixed, .fixedLayout),
            ("OEBPS/content.opf", missing, .invalidPackage)
        ]
        for (file, xml, expected) in cases {
            let url = try makeEPUB(files: [file: Data(xml.utf8)])
            XCTAssertThrowsError(try EPUBBook(url: url)) { error in
                XCTAssertEqual(error as? EPUBBookError, expected)
            }
        }
    }
}
