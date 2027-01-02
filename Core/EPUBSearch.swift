import Foundation
import SereinEPUB
import os

enum EPUBSearch {
    private static let logger = Logger(subsystem: "local.yfff.Serein", category: "EPUBSearch")
    static let matchLimit = 50_000

    static func matches(in url: URL, query: String, options: SearchOptions) -> [DocumentSearchMatch] {
        guard !query.isEmpty, !Task.isCancelled else { return [] }
        let book: EPUBBook
        do {
            book = try EPUBBook(url: url)
        } catch {
            if !Task.isCancelled { logger.error("Could not search EPUB: \(error.localizedDescription)") }
            return []
        }

        let compare: NSString.CompareOptions = options.isCaseSensitive ? [] : .caseInsensitive
        var matches: [DocumentSearchMatch] = []
        for index in book.paths.indices {
            guard !Task.isCancelled else { return [] }
            do {
                try autoreleasepool {
                    let text = try book.chapter(at: index, includeFormatting: false).text as NSString
                    var start = 0
                    var window = NSRange()
                    var excerpt = ""
                    while start < text.length, !Task.isCancelled {
                        let range = text.range(of: query, options: compare, range: NSRange(start..<text.length))
                        guard range.length > 0 else { break }
                        start = NSMaxRange(range)
                        if options.matchesWholeWords && !DocumentSearchService.selectionMatchesWholeWord(range, in: text) { continue }
                        // Nearby hits share a small excerpt. Only visible rows need a formatted preview.
                        if min(start + 44, text.length) > NSMaxRange(window) {
                            let bounds = max(0, range.location - 36)..<min(start + 256, text.length)
                            window = text.rangeOfComposedCharacterSequences(for: NSRange(bounds))
                            excerpt = text.substring(with: window)
                        }
                        matches.append(DocumentSearchMatch(
                            matchIndex: matches.count, location: .chapter(index), textRange: range,
                            content: .excerpt(excerpt, start: window.location, length: text.length)
                        ))
                        if matches.count == matchLimit { break }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return [] }
                logger.error("Could not search chapter \(index): \(error.localizedDescription)")
            }
            if matches.count == matchLimit { break }
        }
        return matches
    }
}
