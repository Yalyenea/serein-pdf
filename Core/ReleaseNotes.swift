import Foundation

/// GitHub Releases uses the current version's section of CHANGELOG.md.
/// Extracts upgrade notices, localized highlights, or user-facing summary items.
struct ReleaseNotes: Equatable {
    struct Span: Equatable {
        var text: String
        var isCode: Bool
    }

    struct Item: Equatable {
        var title: String
        var instruction: String
        var spans: [Span]

        init(title: String, instruction: String, spans: [Span]? = nil) {
            self.title = title
            self.instruction = instruction
            self.spans = spans ?? (instruction.isEmpty ? [] : [Span(text: instruction, isCode: false)])
        }
    }

    private static let ignoredFallbackSections: Set<String> = [
        "website", "development", "ci", "chore", "internal", "docs", "documentation", "build", "testing",
    ]

    let notice: String?
    let noticeSpans: [Span]
    let items: [Item]

    init(body: String) {
        var sections: [(title: String, bullets: [String])] = [("", [])]
        var noticeLines: [String] = []
        var introduction = ""

        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Install on Apple silicon") { break }
            if line.hasPrefix("## [") { continue }
            if line.hasPrefix("#") {
                let title = line.drop(while: { $0 == "#" || $0 == " " })
                sections.append((Self.plain(String(title)), []))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                sections[sections.count - 1].bullets.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("> ") {
                let quote = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !quote.isEmpty { noticeLines.append(quote) }
            } else if introduction.isEmpty, sections.count == 1, sections[0].bullets.isEmpty {
                introduction = line
            }
        }

        if noticeLines.isEmpty {
            notice = nil
            noticeSpans = []
        } else {
            let merged = noticeLines.joined(separator: " ")
            let parsed = Self.parseSpans(merged)
            noticeSpans = parsed
            notice = parsed.map(\.text).joined()
        }

        let preferred = L10n.text("what's new", "更新亮点")
        let highlights = sections.compactMap { section -> (title: String, bullets: [String])? in
            let normalized = section.title.lowercased().replacingOccurrences(of: "’", with: "'")
            guard normalized == "what's new" || normalized == "更新亮点", !section.bullets.isEmpty else { return nil }
            return (normalized, section.bullets)
        }

        let changes: [Item]
        if let highlight = highlights.first(where: { $0.title == preferred }) ?? highlights.first {
            changes = highlight.bullets.prefix(5).map(Self.item)
        } else {
            let userSections = sections.filter { section in
                !Self.ignoredFallbackSections.contains(section.title.lowercased()) && !section.bullets.isEmpty
            }
            var collected: [Item] = []
            // Round-robin across user-facing sections so broad releases stay balanced up to 5 items.
            var depth = 0
            while collected.count < 5 {
                var addedAtDepth = false
                for section in userSections {
                    guard depth < section.bullets.count else { continue }
                    let bullet = section.bullets[depth]
                    if section.title.isEmpty {
                        collected.append(Self.item(bullet))
                    } else {
                        let parsed = Self.item(bullet)
                        let title = parsed.title.isEmpty ? section.title : parsed.title
                        collected.append(Item(title: title, instruction: parsed.instruction, spans: parsed.spans))
                    }
                    addedAtDepth = true
                    if collected.count == 5 { break }
                }
                if !addedAtDepth { break }
                depth += 1
            }
            changes = collected
        }

        if changes.isEmpty && notice == nil && !introduction.isEmpty {
            let parsed = Self.parseSpans(introduction)
            items = [Item(title: "", instruction: parsed.map(\.text).joined(), spans: parsed)]
        } else {
            items = changes
        }
    }

    private static func item(_ bullet: String) -> Item {
        if bullet.hasPrefix("**"), let end = bullet.dropFirst(2).range(of: "**") {
            let title = String(bullet.dropFirst(2)[..<end.lowerBound])
            let rest = String(bullet[end.upperBound...].drop(while: { " :：—–-".contains($0) }))
            let spans = parseSpans(rest)
            return Item(title: title, instruction: spans.map(\.text).joined(), spans: spans)
        }
        let spans = parseSpans(bullet)
        return Item(title: "", instruction: spans.map(\.text).joined(), spans: spans)
    }

    static func parseSpans(_ text: String) -> [Span] {
        // Split inline code (`...`) before stripping markdown links/emphasis so shortcuts keep code styling.
        var result: [Span] = []
        var remainder = text[...]
        while let open = remainder.firstIndex(of: "`") {
            let before = remainder[..<open]
            if !before.isEmpty {
                let cleaned = plain(String(before))
                if !cleaned.isEmpty { result.append(Span(text: cleaned, isCode: false)) }
            }
            let afterOpen = remainder.index(after: open)
            if let close = remainder[afterOpen...].firstIndex(of: "`") {
                let code = String(remainder[afterOpen..<close])
                if !code.isEmpty { result.append(Span(text: code, isCode: true)) }
                remainder = remainder[remainder.index(after: close)...]
            } else {
                let tail = plain(String(remainder[open...]))
                if !tail.isEmpty { result.append(Span(text: tail, isCode: false)) }
                remainder = remainder[remainder.endIndex...]
                break
            }
        }
        if !remainder.isEmpty {
            let cleaned = plain(String(remainder))
            if !cleaned.isEmpty { result.append(Span(text: cleaned, isCode: false)) }
        }
        return result
    }

    private static func plain(_ text: String) -> String {
        // Only render text, never links or images supplied in a release.
        let value = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return value.map { String($0.characters) } ?? text
    }
}
