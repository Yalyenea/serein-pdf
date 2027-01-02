import Foundation
import func libxml2.htmlEntityLookup

public struct EPUBChapter: Sendable {
    public let text: String
    /// Offsets use the same UTF-16 coordinates as TextKit and NSString.
    public let anchors: [String: Int]
    /// Plain text needs no run. Styled ranges are ordered and disjoint.
    public let runs: [EPUBRun]

    static func parse(_ data: Data, at path: String, includeFormatting: Bool = true) throws -> EPUBChapter {
        let delegate = ChapterParser(path: path, includeFormatting: includeFormatting)
        let parser = try EPUBXML.parse(EPUBXML.normalizedXHTML(data), delegate: delegate)
        guard parser.hasBody else { throw EPUBBookError.invalidPackage }
        return EPUBChapter(text: parser.text, anchors: parser.anchors, runs: parser.runs)
    }
}

public struct EPUBRun: Sendable {
    public fileprivate(set) var range: NSRange
    public let style: EPUBStyle
    public let link: EPUBTarget?
    public let image: EPUBImage?
}

public struct EPUBImage: Sendable {
    public let path: String
    public let alternative: String?
}

extension EPUBBook {
    /// Searches use the same character stream without allocating ranges or anchors.
    public func chapter(at index: Int, includeFormatting: Bool = true) throws -> EPUBChapter {
        guard paths.indices.contains(index) else { throw EPUBBookError.invalidPackage }
        let path = paths[index]
        let data = try archive.data(at: path, limit: 16 << 20)
        return try EPUBChapter.parse(data, at: path, includeFormatting: includeFormatting)
    }
}

extension EPUBXML {
    // XMLParser cannot resolve XHTML named entities without loading an external DTD.
    // Substitute only non-ASCII HTML 4 names and leave the XML entities to the parser.
    static func normalizedXHTML(_ data: Data) throws -> Data {
        guard data.withUnsafeBytes({ $0.contains(UInt8(ascii: "&")) }) else { return data }
        // Keep the XML declaration and byte order intact when an older book uses UTF-16.
        let encoding: String.Encoding
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0x3C, 0]) {
            encoding = .utf16LittleEndian
        } else if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0, 0x3C]) {
            encoding = .utf16BigEndian
        } else {
            return replacingEntities(in: data)
        }
        guard let xml = String(data: data, encoding: encoding),
              let result = String(decoding: replacingEntities(in: Data(xml.utf8)), as: UTF8.self).data(using: encoding)
        else { throw EPUBBookError.invalidPackage }
        return result
    }

    private static func replacingEntities(in data: Data) -> Data {
        data.withUnsafeBytes { bytes in
            var output = Data()
            var copied = 0
            var cursor = 0
            while cursor < bytes.count {
                let i = cursor
                cursor += 1
                if bytes[i] == UInt8(ascii: "<"), bytes[i...].starts(with: "<![CDATA[".utf8) {
                    while cursor < bytes.count && !bytes[cursor...].starts(with: "]]>".utf8) { cursor += 1 }
                    continue
                }
                guard bytes[i] == UInt8(ascii: "&"), cursor < bytes.count, bytes[cursor] != UInt8(ascii: "#"),
                      let semi = bytes[cursor...].prefix(10).firstIndex(of: UInt8(ascii: ";")),
                      !bytes[cursor..<semi].contains(0) else { continue }
                if Task.isCancelled { return data }
                let name = String(decoding: bytes[cursor..<semi], as: UTF8.self)
                guard let value = htmlEntityLookup(name)?.pointee.value, value > 127,
                      let scalar = Unicode.Scalar(value) else { continue }
                if copied == 0 { output.reserveCapacity(bytes.count) }
                output.append(contentsOf: bytes[copied..<i])
                output.append(contentsOf: String(scalar).utf8)
                copied = semi + 1
                cursor = copied
            }
            guard copied > 0 else { return data }
            output.append(contentsOf: bytes[copied...])
            return output
        }
    }
}

private final class ChapterParser: EPUBXML {
    private enum Separator { case space, wrap, paragraph, column }

    private struct Frame {
        var style: EPUBStyle = []
        var link: EPUBTarget?
        var nextItem: Int?
        var isFigure = false
    }

    private let path: String
    private let includeFormatting: Bool
    private var stack: [Frame] = []
    private var skipped = 0
    private var offset = 0
    private var pendingIDs: [String] = []
    private var separator: Separator?
    private var marker = ""
    var hasBody = false
    var text = ""
    var anchors: [String: Int] = [:]
    var runs: [EPUBRun] = []

    init(path: String, includeFormatting: Bool) {
        self.path = path
        self.includeFormatting = includeFormatting
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard !Task.isCancelled else { parser.abortParsing(); return }
        guard name == "body" || !stack.isEmpty else { return }
        guard skipped == 0 else { skipped += 1; return }
        guard stack.count < 128, anchors.count + pendingIDs.count < 65_536,
              runs.count < 65_536, (attributes["style"]?.utf8.count ?? 0) <= 16_384 else {
            abort(parser, .resourceTooLarge)
            return
        }
        hasBody = true
        var frame = stack.last ?? Frame()
        if name == "figure" || attributes["role"] == "figure" {
            frame.isFigure = true
            frame.style.insert(.center)
        }
        guard frame.style.apply(name, attributes: attributes) else { skipped = 1; return }
        if includeFormatting,
           let id = attributes["id"] ?? attributes["xml:id"] ?? (name == "a" ? attributes["name"] : nil) {
            pendingIDs.append(id)
        }
        if isBlock(name) { breakLine() }
        switch name {
        case "a" where includeFormatting:
            if let href = attributes["href"] { frame.link = resolve(href, relativeTo: path, parser: parser) }
        case "img", "image":
            let source = name == "img" ? attributes["src"]
                : attributes["href"] ?? attributes.first { $0.key.hasSuffix(":href") }?.value
            if let source, let image = resolve(source, relativeTo: path, parser: parser), image.path != path {
                write("\u{FFFC}", frame, image: EPUBImage(path: image.path, alternative: attributes["alt"]))
                if frame.isFigure { breakLine() }
            }
        case "br":
            if separator == .space || separator == .wrap { separator = nil }
            write("\n", Frame())
        case "ol":
            frame.nextItem = Int(Int32(attributes["start"] ?? "") ?? 1)
        case "ul":
            frame.nextItem = nil
        case "li":
            if let number = frame.nextItem {
                marker = "\(number). "
                stack[stack.count - 1].nextItem = number + 1
            } else {
                marker = "• "
            }
        default: break
        }
        stack.append(frame)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard skipped == 0 else { skipped -= 1; return }
        guard !stack.isEmpty else { return }
        stack.removeLast()
        if isBlock(name) { breakLine() }
        if name == "td" || name == "th" { separator = .column }
        if name == "li" { marker = "" }
        if name == "body" { resolveAnchors() }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipped == 0, let frame = stack.last else { return }
        guard !Task.isCancelled else { parser.abortParsing(); return }
        guard runs.count < 65_536 else { abort(parser, .resourceTooLarge); return }
        if frame.style.contains(.preformatted) {
            write(string, frame)
            return
        }
        // Collapse only XML whitespace, preserving non-breaking spaces and CJK indentation.
        var chunk = string
        chunk.withUTF8 { bytes in
            var start = 0
            var i = 0
            while i < bytes.count {
                guard bytes[i].isXMLSpace else { i += 1; continue }
                let end = i
                var wrapped = false
                while i < bytes.count, bytes[i].isXMLSpace {
                    if bytes[i] == 10 || bytes[i] == 13 { wrapped = true }
                    i += 1
                }
                if end > start, i < bytes.count, i == end + 1, bytes[end] == 32 { continue }
                if start < end { write(String(decoding: bytes[start..<end], as: UTF8.self), frame) }
                if !text.isEmpty, text.utf8.last != 10, separator == nil || separator == .space {
                    separator = wrapped ? .wrap : .space
                }
                start = i
            }
            if start < bytes.count {
                write(start == 0 ? string : String(decoding: bytes[start...], as: UTF8.self), frame)
            }
        }
    }

    private func isBlock(_ name: String) -> Bool {
        switch name {
        case "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "header", "footer",
             "aside", "blockquote", "pre", "ol", "ul", "li", "dt", "dd", "figure", "figcaption",
             "table", "tr", "caption", "hr", "address", "nav", "main", "center": true
        default: false
        }
    }

    private func breakLine() {
        if !text.isEmpty, text.utf8.last != 10 { separator = .paragraph }
    }

    // Resolve an empty anchor at the next visible character, after any pending block break.
    private func resolveAnchors() {
        guard !pendingIDs.isEmpty else { return }
        for id in pendingIDs where anchors[id] == nil { anchors[id] = offset }
        pendingIDs.removeAll(keepingCapacity: true)
    }

    private func write(_ value: String, _ frame: Frame, image: EPUBImage? = nil) {
        guard !value.isEmpty else { return }
        // Soft source wraps between ideographs must not introduce spaces into search text.
        let gap: String = switch separator {
        case .paragraph: "\n"
        case .column: "\t"
        case .space: " "
        case .wrap: text.unicodeScalars.last?.joinsCJK == true && value.unicodeScalars.first?.joinsCJK == true ? "" : " "
        case nil: ""
        }
        let adjacent = gap == " " && marker.isEmpty ? offset : nil
        if !gap.isEmpty {
            text.append(gap)
            offset += 1
        }
        separator = nil
        resolveAnchors()
        if !marker.isEmpty {
            text.append(marker)
            offset += marker.utf16.count
            marker = ""
        }
        let start = offset
        text.append(value)
        guard includeFormatting else { return }
        offset += value.utf16.count
        guard !frame.style.isEmpty || frame.link != nil || image != nil else { return }
        if image == nil, let last = runs.last, last.image == nil, last.style == frame.style,
           last.link == frame.link, NSMaxRange(last.range) == (adjacent ?? start) {
            runs[runs.count - 1].range.length = offset - last.range.location
        } else {
            runs.append(EPUBRun(range: NSRange(location: start, length: offset - start),
                                style: frame.style, link: frame.link, image: image))
        }
    }
}

private extension UInt8 {
    var isXMLSpace: Bool { self == 32 || self == 9 || self == 10 || self == 13 }
}

private extension Unicode.Scalar {
    var joinsCJK: Bool {
        switch value {
        case 0x3000...0x30FF, 0xFF01...0xFF60, 0x2018...0x201F: true
        default: properties.isIdeographic
        }
    }
}
