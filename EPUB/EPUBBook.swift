import Foundation

public enum EPUBBookError: Error, Sendable {
    case invalidPackage
    case protectedContent
    case fixedLayout
    case unsupportedFormat
    case resourceTooLarge
}

public struct EPUBOutline: Sendable {
    public let title: String
    public let target: EPUBTarget?
    public let children: [EPUBOutline]
}

public final class EPUBBook: Sendable {
    public let title: String?
    public let paths: [String]
    public let contents: [EPUBOutline]
    let archive: EPUBArchive
    private let indices: [String: Int]

    public init(url: URL) throws {
        let archive = try EPUBArchive(url: url)
        guard try archive.data(at: "mimetype", limit: 20) == Data("application/epub+zip".utf8) else {
            throw EPUBBookError.invalidPackage
        }
        if archive.contains("META-INF/encryption.xml") {
            let data = try archive.data(at: "META-INF/encryption.xml", limit: 512 * 1024)
            try EPUBXML.parse(data, delegate: Encryption())
        }
        let container = try archive.data(at: "META-INF/container.xml", limit: 128 * 1024)
        let root = try EPUBXML.parse(container, delegate: Container())
        guard let file = root.packageFile else { throw EPUBBookError.invalidPackage }
        let data = try archive.data(at: file, limit: 4 * 1024 * 1024)
        let package = try EPUBXML.parse(data, delegate: Package())
        guard !package.spine.isEmpty else { throw EPUBBookError.invalidPackage }

        let paths = try package.spine.map { id in
            try Task.checkCancellation()
            guard let item = package.items[id] else { throw EPUBBookError.invalidPackage }
            guard item.type == "application/xhtml+xml" || item.type == "text/html" else {
                throw EPUBBookError.unsupportedFormat
            }
            guard let target = try package.resolve(item.href, relativeTo: file) else {
                throw EPUBBookError.invalidPackage
            }
            return target.path
        }
        self.archive = archive
        self.paths = paths
        title = package.title
        indices = Dictionary(zip(paths, paths.indices), uniquingKeysWith: { first, _ in first })

        if let nav = package.navigation {
            guard let path = EPUBTarget.resolve(nav.href, relativeTo: file)?.path else {
                throw EPUBBookError.invalidPackage
            }
            let ncx = nav.type == "application/x-dtbncx+xml"
            let data = try archive.data(at: path, limit: 4 * 1024 * 1024)
            let parser = Navigation(file: path, ncx: ncx, indices: indices)
            try EPUBXML.parse(ncx ? data : EPUBXML.normalizedXHTML(data), delegate: parser)
            contents = parser.contents
        } else {
            contents = []
        }
    }

    public func index(of path: String) -> Int? { indices[path] }
}

class EPUBXML: NSObject, XMLParserDelegate {
    private var error: EPUBBookError?
    private var pathBytes = 0

    @discardableResult
    static func parse<T: EPUBXML>(_ data: Data, delegate: T) throws -> T {
        try Task.checkCancellation()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = delegate
        let parsed = parser.parse()
        try Task.checkCancellation()
        if let error = delegate.error { throw error }
        guard parsed else { throw EPUBBookError.invalidPackage }
        return delegate
    }

    func abort(_ parser: XMLParser, _ error: EPUBBookError) {
        self.error = error
        parser.abortParsing()
    }

    // A tiny relative href can repeat a very long directory path thousands of times.
    func resolve(_ href: String, relativeTo file: String) throws(EPUBBookError) -> EPUBTarget? {
        pathBytes += file.utf8.count + href.utf8.count
        guard pathBytes <= 16 << 20 else { throw .resourceTooLarge }
        return EPUBTarget.resolve(href, relativeTo: file)
    }

    func resolve(_ href: String, relativeTo file: String, parser: XMLParser) -> EPUBTarget? {
        do {
            return try resolve(href, relativeTo: file)
        } catch {
            abort(parser, error)
            return nil
        }
    }

    // Allow standard public DOCTYPEs, but never expand a book's own entity definitions.
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        abort(parser, .invalidPackage)
    }

    func parser(_ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String,
                forElement elementName: String, type: String?, defaultValue: String?) {
        abort(parser, .invalidPackage)
    }
}

private final class Container: EPUBXML {
    var packageFile: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard name == "rootfile", packageFile == nil,
              attributes["media-type"] == "application/oebps-package+xml",
              let href = attributes["full-path"] else { return }
        packageFile = EPUBTarget.resolve(href, relativeTo: "")?.path
    }
}

private final class Encryption: EPUBXML {
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard name == "EncryptionMethod" else { return }
        // Embedded font obfuscation is independent of DRM on reading content.
        switch attributes["Algorithm"] {
        case "http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC": return
        default: abort(parser, .protectedContent)
        }
    }
}

private final class Package: EPUBXML {
    struct Item {
        let href: String
        let type: String
    }

    var title: String?
    var items: [String: Item] = [:]
    var spine: [String] = []
    var navigation: Item? { nav ?? tocID.flatMap { items[$0] } }
    private var nav: Item?
    private var tocID: String?
    private var elements: [String] = []
    private var text: String?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if Task.isCancelled { return parser.abortParsing() }
        let parent = elements.last
        elements.append(name)
        switch (parent, name) {
        case (nil, "package"): break
        case (nil, _): abort(parser, .invalidPackage)
        case ("metadata", "title") where title == nil:
            text = ""
        case ("metadata", "meta"):
            if attributes["property"] == "rendition:layout" { text = "" }
            if attributes["name"] == "fixed-layout", attributes["content"] == "true" {
                abort(parser, .fixedLayout)
            }
        case ("manifest", "item"):
            guard let id = attributes["id"], let href = attributes["href"],
                  let type = attributes["media-type"], items[id] == nil else {
                return abort(parser, .invalidPackage)
            }
            let item = Item(href: href, type: type)
            items[id] = item
            if attributes["properties"]?.split(whereSeparator: \.isWhitespace).contains("nav") == true {
                nav = item
            }
        case ("package", "spine"):
            tocID = attributes["toc"]
        case ("spine", "itemref"):
            guard let id = attributes["idref"] else { return abort(parser, .invalidPackage) }
            if attributes["properties"]?.split(whereSeparator: \.isWhitespace).contains("rendition:layout-pre-paginated") == true {
                return abort(parser, .fixedLayout)
            }
            spine.append(id)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text?.append(string)
        if let text, text.utf8.count > 16_384 { abort(parser, .resourceTooLarge) }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        elements.removeLast()
        guard let text, elements.last == "metadata" else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "title", !value.isEmpty { title = value }
        if name == "meta", value == "pre-paginated" { abort(parser, .fixedLayout) }
        self.text = nil
    }
}

private final class Navigation: EPUBXML {
    private struct Entry {
        var title = ""
        var target: EPUBTarget?
        var children: [EPUBOutline] = []
    }

    private let file: String
    private let ncx: Bool
    private let indices: [String: Int]
    private var inContents = false
    private var entryCount = 0
    private var entries: [Entry] = []
    var contents: [EPUBOutline] = []

    init(file: String, ncx: Bool, indices: [String: Int]) {
        self.file = file
        self.ncx = ncx
        self.indices = indices
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if Task.isCancelled { return parser.abortParsing() }
        if !inContents {
            if ncx {
                inContents = name == "navMap"
            } else if name == "nav" {
                inContents = attributes.contains { key, value in
                    key.hasSuffix(":type") && value.split(whereSeparator: \.isWhitespace).contains("toc")
                } || attributes["role"] == "doc-toc"
            }
            return
        }
        if name == (ncx ? "navPoint" : "li") {
            guard entries.count < 64, entryCount < 10_000 else { return abort(parser, .resourceTooLarge) }
            entryCount += 1
            entries.append(Entry())
        } else if name == "img", let alt = attributes["alt"] {
            self.parser(parser, foundCharacters: alt)
        } else if !entries.isEmpty, name == (ncx ? "content" : "a"),
                  let href = attributes[ncx ? "src" : "href"],
                  let target = resolve(href, relativeTo: file, parser: parser), indices[target.path] != nil {
            entries[entries.count - 1].target = target
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let index = entries.indices.last else { return }
        entries[index].title.append(string)
        if entries[index].title.utf8.count > 16_384 { abort(parser, .resourceTooLarge) }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == (ncx ? "navMap" : "nav") { inContents = false }
        guard name == (ncx ? "navPoint" : "li"), let entry = entries.popLast() else { return }
        guard entry.target != nil || !entry.children.isEmpty else { return }
        let title = entry.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let node = EPUBOutline(title: title, target: entry.target, children: entry.children)
        if entries.isEmpty {
            contents.append(node)
        } else {
            entries[entries.count - 1].children.append(node)
        }
    }
}
