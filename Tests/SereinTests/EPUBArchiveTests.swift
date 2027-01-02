import Foundation
import XCTest
@testable import SereinEPUB

final class EPUBArchiveTests: XCTestCase {
    // Python zipfile: stored "mimetype" and deflated "ab/c.txt" with 600 bytes of text.
    private let fixture = Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3pp
        cFBLAwQUAAAACAAAACEAoqoLiw4AAABYAgAACAAAAGFiL2MudHh0S04sSclPTx4lR0mqkgBQSwEC
        FAMUAAAAAAAAACEAb2GrLBQAAAAUAAAACAAAAAAAAAAAAAAAgAEAAAAAbWltZXR5cGVQSwECFAMU
        AAAACAAAACEAoqoLiw4AAABYAgAACAAAAAAAAAAAAAAAgAE6AAAAYWIvYy50eHRQSwUGAAAAAAIA
        AgBsAAAAbgAAAAAA
        """, options: .ignoreUnknownCharacters)!
    private let chapterHeader = 58
    private let chapterRecord = 164

    private func archive(_ bytes: Data) throws -> EPUBArchive {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).epub")
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try EPUBArchive(url: url)
    }

    func testIndexedReadsAndSizeLimits() throws {
        var bytes = fixture
        bytes[bytes.count - 2] = 4
        bytes.append(contentsOf: "note".utf8)
        let book = try archive(bytes)
        XCTAssertTrue(book.contains("ab/c.txt"))
        XCTAssertFalse(book.contains("AB/c.txt"))
        XCTAssertThrowsError(try book.data(at: "missing", limit: 1)) {
            XCTAssertEqual($0 as? EPUBBookError, .invalidPackage)
        }
        XCTAssertThrowsError(try book.data(at: "ab/c.txt", limit: 599)) {
            XCTAssertEqual($0 as? EPUBBookError, .resourceTooLarge)
        }
        XCTAssertEqual(try book.data(at: "ab/c.txt", limit: 600), Data(String(repeating: "catdog", count: 100).utf8))
        XCTAssertEqual(try book.data(at: "mimetype", limit: 20), Data("application/epub+zip".utf8))
    }

    func testChecksIntegrityOnlyForRequestedEntry() throws {
        var bytes = fixture
        bytes[38] ^= 1 // First byte of stored payload.
        let book = try archive(bytes)
        XCTAssertEqual(try book.data(at: "ab/c.txt", limit: 600).count, 600)
        XCTAssertThrowsError(try book.data(at: "mimetype", limit: 20))
    }

    func testRejectsUnderstatedOutputAndCorruptLocalHeaders() throws {
        for offset in [chapterRecord + 24, chapterHeader + 30, chapterHeader + 28] {
            var bytes = fixture
            bytes[offset] &-= 1
            let book = try archive(bytes)
            XCTAssertThrowsError(try book.data(at: "ab/c.txt", limit: 600))
        }
    }

    func testRejectsUnsafeOrAmbiguousPaths() {
        for path in ["../a.txt", "/abc.txt", "ab\\c.txt", "mimetype"] {
            var bytes = fixture
            let name = chapterRecord + 46
            bytes.replaceSubrange(name..<(name + 8), with: path.utf8)
            XCTAssertThrowsError(try archive(bytes))
        }
    }

    func testRejectsTruncatedEncryptedAndOutOfBoundsEntries() {
        XCTAssertThrowsError(try archive(fixture.dropLast()))
        for offset in [chapterRecord + 8, chapterRecord + 29, chapterRecord + 45, fixture.count - 7] {
            var bytes = fixture
            bytes[offset] = 0xff
            XCTAssertThrowsError(try archive(bytes))
        }
    }
}
