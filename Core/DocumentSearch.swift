import Foundation
import PDFKit

enum SearchLocation: Hashable, Sendable {
    case page(Int)
    case chapter(Int)

    var index: Int {
        switch self {
        case .page(let index), .chapter(let index): index
        }
    }

    var title: String {
        switch self {
        case .page(let index): L10n.pageTitle(index)
        case .chapter(let index): L10n.text("Section \(index + 1)", "第 \(index + 1) 节")
        }
    }
}

struct DocumentSearchMatch: Sendable {
    enum Content: Sendable {
        case snippet(String, NSRange)
        case excerpt(String, start: Int, length: Int)
    }

    let matchIndex: Int
    let location: SearchLocation
    let textRange: NSRange
    let content: Content

    var preview: (text: String, range: NSRange) {
        switch content {
        case let .snippet(text, range): return (text, range)
        case let .excerpt(text, start, length):
            let range = NSRange(location: textRange.location - start, length: textRange.length)
            return DocumentSearchService.previewSnippet(
                in: text, around: Range(range, in: text), matchedText: (text as NSString).substring(with: range),
                includesStart: start == 0, includesEnd: start + text.utf16.count == length
            )
        }
    }
}

struct SearchOptions: Equatable, Sendable {
    var isCaseSensitive: Bool = false
    var matchesWholeWords: Bool = false

    static let `default` = SearchOptions()
}

struct DocumentSearchCache {
    var query: String = ""
    var options: SearchOptions = .default
    var matches: [DocumentSearchMatch] = []

    mutating func clear() {
        query = ""
        options = .default
        matches = []
    }
}

struct SearchSidebarMatch {
    let sessionID: UUID
    let result: DocumentSearchMatch

    var matchIndex: Int { result.matchIndex }
    var location: SearchLocation { result.location }
    var textRange: NSRange { result.textRange }
    var matchedText: String {
        let preview = result.preview
        return (preview.text as NSString).substring(with: preview.range)
    }
}

struct SearchSidebarSection {
    enum Heading {
        case location(SearchLocation)
        case document(String)
        case epubLimit

        var title: String {
            switch self {
            case .location(let location): location.title
            case .document(let name): name
            case .epubLimit:
                L10n.text("Up to \(EPUBSearch.matchLimit) matches per EPUB", "每本 EPUB 最多显示 \(EPUBSearch.matchLimit) 条结果")
            }
        }
    }
    let heading: Heading
    var title: String { heading.title }
    let sessionID: UUID
    let results: [DocumentSearchMatch]

    var matches: LazyMapCollection<[DocumentSearchMatch], SearchSidebarMatch> {
        results.lazy.map { SearchSidebarMatch(sessionID: sessionID, result: $0) }
    }
}

struct SearchSnapshotSource: Equatable {
    struct Target: Equatable {
        let sessionID: UUID
        let sessionTitle: String
        let url: URL
        let fileSnapshot: PDFFileSnapshot?
    }

    let query: String
    let scope: SearchScope
    let options: SearchOptions
    let targets: [Target]
}

struct SearchSnapshot {
    let source: SearchSnapshotSource
    let sections: [SearchSidebarSection]
    let matchesBySessionID: [UUID: [DocumentSearchMatch]]
    let totalMatches: Int
    let isSearching: Bool

    var query: String { source.query }
    var scope: SearchScope { source.scope }
    var options: SearchOptions { source.options }
    var reachedEPUBLimit: Bool {
        source.targets.contains {
            matchesBySessionID[$0.sessionID]?.count == EPUBSearch.matchLimit && DocumentKind(url: $0.url) == .epub
        }
    }

    func matches(for sessionID: UUID) -> [DocumentSearchMatch] {
        matchesBySessionID[sessionID] ?? []
    }

    static func make(
        source: SearchSnapshotSource,
        matchesBySessionID: [UUID: [DocumentSearchMatch]],
        isSearching: Bool
    ) -> SearchSnapshot {
        let sections: [SearchSidebarSection]
        switch source.scope {
        case .currentDocument:
            guard let target = source.targets.first else {
                sections = []
                break
            }
            let grouped = Dictionary(
                grouping: matchesBySessionID[target.sessionID, default: []],
                by: \DocumentSearchMatch.location
            )
            sections = grouped.keys.sorted { $0.index < $1.index }.map { location in
                SearchSidebarSection(
                    heading: .location(location),
                    sessionID: target.sessionID, results: grouped[location, default: []]
                )
            }
        case .allOpen:
            sections = source.targets.compactMap { target in
                let matches = matchesBySessionID[target.sessionID, default: []]
                guard matches.isEmpty == false else { return nil }
                return SearchSidebarSection(
                    heading: .document(target.sessionTitle),
                    sessionID: target.sessionID, results: matches
                )
            }
        }

        return SearchSnapshot(
            source: source,
            sections: sections,
            matchesBySessionID: matchesBySessionID,
            totalMatches: matchesBySessionID.values.reduce(0) { $0 + $1.count },
            isSearching: isSearching
        )
    }

    static func empty(
        query: String = "",
        scope: SearchScope = .currentDocument,
        options: SearchOptions = .default
    ) -> SearchSnapshot {
        SearchSnapshot(
            source: SearchSnapshotSource(query: query, scope: scope, options: options, targets: []),
            sections: [],
            matchesBySessionID: [:],
            totalMatches: 0,
            isSearching: false
        )
    }
}

/// Search one target at a time without pinning the reader's live documents.
@MainActor
final class DocumentSearchOperation: NSObject {
    typealias UpdateHandler = ([UUID: [DocumentSearchMatch]], Bool) -> Void

    let source: SearchSnapshotSource
    var onUpdate: UpdateHandler?

    private var matchesBySessionID: [UUID: [DocumentSearchMatch]]
    private var targetIndex = 0
    private var currentDocument: PDFDocument?
    private var epubSearch: Task<Void, Never>?
    private var currentMatches: [DocumentSearchMatch] = []
    private var currentTextContext = DocumentSearchTextContext()
    private var isCancelled = false
    private let loadDocument: (SearchSnapshotSource.Target) -> PDFDocument?

    init(
        source: SearchSnapshotSource,
        cachedMatchesBySessionID: [UUID: [DocumentSearchMatch]] = [:],
        loadDocument: @escaping (SearchSnapshotSource.Target) -> PDFDocument? = { PDFDocument(url: $0.url) }
    ) {
        self.source = source
        self.loadDocument = loadDocument
        matchesBySessionID = cachedMatchesBySessionID
        super.init()
    }

    deinit { epubSearch?.cancel() }

    func start() {
        guard isCancelled == false else { return }
        onUpdate?(matchesBySessionID, source.targets.isEmpty == false)
        advanceToNextTarget()
    }

    func cancel() {
        guard isCancelled == false else { return }
        isCancelled = true
        epubSearch?.cancel()
        epubSearch = nil
        removeObservers()
        currentDocument?.cancelFindString()
        currentDocument = nil
        currentTextContext = DocumentSearchTextContext()
        currentMatches = []
        onUpdate = nil
    }

    private func advanceToNextTarget() {
        guard isCancelled == false else { return }

        while source.targets.indices.contains(targetIndex),
              matchesBySessionID[source.targets[targetIndex].sessionID] != nil {
            targetIndex += 1
        }

        guard source.targets.indices.contains(targetIndex) else {
            onUpdate?(matchesBySessionID, false)
            return
        }

        let target = source.targets[targetIndex]
        if DocumentKind(url: target.url) == .epub {
            epubSearch = Task.detached(priority: .userInitiated) { [weak self, url = target.url, source] in
                let matches = EPUBSearch.matches(in: url, query: source.query, options: source.options)
                guard !Task.isCancelled else { return }
                await self?.finishTarget(matches)
            }
            return
        }
        guard let document = loadDocument(target) else {
            finishTarget([])
            return
        }

        currentDocument = document
        currentMatches = []
        currentTextContext = DocumentSearchTextContext()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(consumeMatchNotification(_:)),
            name: .PDFDocumentDidFindMatch,
            object: document
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(finishCurrentTargetNotification(_:)),
            name: .PDFDocumentDidEndFind,
            object: document
        )

        let compareOptions: NSString.CompareOptions = source.options.isCaseSensitive ? [] : .caseInsensitive
        document.beginFindString(source.query, withOptions: compareOptions)
    }

    @objc
    private func consumeMatchNotification(_ notification: Notification) {
        guard isCancelled == false,
              let document = currentDocument,
              let selection = notification.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection,
              let match = DocumentSearchService.makeMatch(
                from: selection,
                query: source.query,
                options: source.options,
                matchIndex: currentMatches.count,
                in: document,
                textContext: &currentTextContext
              ) else { return }
        currentMatches.append(match)
    }

    @objc
    private func finishCurrentTargetNotification(_ notification: Notification) {
        finishTarget(currentMatches)
    }

    private func finishTarget(_ matches: [DocumentSearchMatch]) {
        guard isCancelled == false,
              source.targets.indices.contains(targetIndex) else { return }
        let target = source.targets[targetIndex]
        if currentDocument != nil { removeObservers() }
        epubSearch = nil
        matchesBySessionID[target.sessionID] = matches
        currentMatches = []
        currentDocument = nil
        currentTextContext = DocumentSearchTextContext()
        targetIndex += 1
        let hasMoreTargets = targetIndex < source.targets.count
        onUpdate?(matchesBySessionID, hasMoreTargets)
        if hasMoreTargets {
            DispatchQueue.main.async { [weak self] in
                self?.advanceToNextTarget()
            }
        }
    }

    private func removeObservers() {
        NotificationCenter.default.removeObserver(self, name: .PDFDocumentDidFindMatch, object: currentDocument)
        NotificationCenter.default.removeObserver(self, name: .PDFDocumentDidEndFind, object: currentDocument)
    }
}

private struct DocumentSearchTextContext {
    var pageIndex: Int?
    var pageText = ""
}

enum DocumentSearchService {
    private static let wordCharacters = CharacterSet.alphanumerics
        .union(.nonBaseCharacters)
        .union(CharacterSet(charactersIn: "_"))

    fileprivate static func makeMatch(
        from selection: PDFSelection,
        query: String,
        options: SearchOptions,
        matchIndex: Int,
        in document: PDFDocument,
        textContext: inout DocumentSearchTextContext
    ) -> DocumentSearchMatch? {
        guard let page = selection.pages.first else { return nil }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return nil }
        let textRange = selection.range(at: 0, on: page)
        guard textRange.location != NSNotFound, textRange.length > 0 else { return nil }
        if textContext.pageIndex != pageIndex {
            textContext.pageIndex = pageIndex
            textContext.pageText = page.string ?? ""
        }
        let pageText = textContext.pageText
        if options.matchesWholeWords && !selectionMatchesWholeWord(textRange, in: pageText as NSString) { return nil }
        let matchRange = Range(textRange, in: pageText)
        let preview = previewSnippet(in: pageText, around: matchRange, matchedText: selection.string ?? query)

        return DocumentSearchMatch(
            matchIndex: matchIndex,
            location: .page(pageIndex),
            textRange: textRange,
            content: .snippet(preview.text, preview.range)
        )
    }

    static func selectionMatchesWholeWord(_ range: NSRange, in text: NSString) -> Bool {
        guard range.location != NSNotFound,
              range.length > 0,
              range.location >= 0,
              NSMaxRange(range) <= text.length else { return false }

        let startsWithWordCharacter = isWordCharacter(in: text, at: range.location)
        let endsWithWordCharacter = isWordCharacter(in: text, at: NSMaxRange(range) - 1)
        let hasWordCharacterBefore = range.location > 0
            && isWordCharacter(in: text, at: range.location - 1)
        let hasWordCharacterAfter = NSMaxRange(range) < text.length
            && isWordCharacter(in: text, at: NSMaxRange(range))

        return (startsWithWordCharacter == false || hasWordCharacterBefore == false)
            && (endsWithWordCharacter == false || hasWordCharacterAfter == false)
    }

    private static func isWordCharacter(in text: NSString, at index: Int) -> Bool {
        guard index >= 0, index < text.length else { return false }
        let range = text.rangeOfComposedCharacterSequence(at: index)
        return text.substring(with: range).unicodeScalars.contains { wordCharacters.contains($0) }
    }

    fileprivate static func previewSnippet(
        in pageText: String,
        around range: Range<String.Index>?,
        matchedText: String,
        includesStart: Bool = true,
        includesEnd: Bool = true
    ) -> (text: String, range: NSRange) {
        let matchedText = normalize(matchedText)
        let length = matchedText.utf16.count
        guard let range else { return (matchedText, NSRange(location: 0, length: length)) }

        let prefixStart = pageText.index(range.lowerBound, offsetBy: -36, limitedBy: pageText.startIndex)
            ?? pageText.startIndex
        let suffixEnd = pageText.index(range.upperBound, offsetBy: 44, limitedBy: pageText.endIndex)
            ?? pageText.endIndex
        // Keep this occurrence distinct when the same word appears repeatedly in the snippet.
        let before = pageText[prefixStart..<range.lowerBound]
        let after = pageText[range.upperBound..<suffixEnd]
        var prefix = normalize(String(before))
        var suffix = normalize(String(after))
        if !prefix.isEmpty, before.last?.isWhitespace == true { prefix += " " }
        if !suffix.isEmpty, after.first?.isWhitespace == true { suffix = " " + suffix }
        if !includesStart || prefixStart != pageText.startIndex { prefix = "…" + prefix }
        if !includesEnd || suffixEnd != pageText.endIndex { suffix += "…" }
        return (prefix + matchedText + suffix, NSRange(location: prefix.utf16.count, length: length))
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
