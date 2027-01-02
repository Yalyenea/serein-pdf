import Foundation
import XCTest

extension XCTestCase {
    func makeEPUB(
        chapters: [String] = ["<p>Sample</p>"],
        title: String = "Sample",
        files: [String: Data] = [:]
    ) throws -> URL {
        let root = try TestPDFFixtures.makeRootDirectory(prefix: "epub")
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        var entries = [
            "mimetype": Data("application/epub+zip".utf8),
            "META-INF/container.xml": Data("""
            <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
              <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """.utf8)
        ]
        var manifest = "", spine = "", contents = ""
        for (index, body) in chapters.enumerated() {
            let id = "chapter\(index + 1)"
            entries["OEBPS/\(id).xhtml"] = Data("""
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
            <head><title>Chapter \(index + 1)</title></head><body>\(body)</body></html>
            """.utf8)
            manifest += #"<item id="\#(id)" href="\#(id).xhtml" media-type="application/xhtml+xml"/>"#
            spine += #"<itemref idref="\#(id)"/>"#
            contents += #"<li><a href="\#(id).xhtml">Chapter \#(index + 1)</a></li>"#
        }
        entries["OEBPS/content.opf"] = Data("""
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title><![CDATA[\(title)]]></dc:title></metadata>
          <manifest><item id="nav" properties="nav" href="nav.xhtml" media-type="application/xhtml+xml"/>\(manifest)</manifest>
          <spine>\(spine)</spine>
        </package>
        """.utf8)
        entries["OEBPS/nav.xhtml"] = Data("""
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <body><nav epub:type="toc"><ol>\(contents)</ol></nav></body></html>
        """.utf8)
        entries.merge(files) { _, replacement in replacement }
        for (path, data) in entries {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qX", "book.epub", "mimetype"] + entries.keys.filter { $0 != "mimetype" }.sorted()
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return root.appendingPathComponent("book.epub")
    }
}
