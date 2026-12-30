import Foundation

/// GitHub Releases uses the current version's section of CHANGELOG.md.
/// Show the lead instruction from each section, or the release author's highlights.
struct ReleaseNotes: Equatable {
    struct Item: Equatable {
        var title: String
        var instruction: String
    }

    let items: [Item]

    init(body: String) {
        var sections: [(title: String, bullets: [String])] = [("", [])]
        var notices = [Item]()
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
                notices.append(Item(title: L10n.text("Before updating", "更新前请注意"),
                                    instruction: Self.plain(String(line.dropFirst(2)))))
            } else if introduction.isEmpty, sections.count == 1, sections[0].bullets.isEmpty {
                introduction = Self.plain(line)
            }
        }

        let preferred = L10n.text("what's new", "更新亮点")
        let highlights = sections.compactMap { section -> (title: String, bullets: [String])? in
            let title = section.title.lowercased().replacingOccurrences(of: "’", with: "'")
            guard title == "what's new" || title == "更新亮点", !section.bullets.isEmpty else { return nil }
            return (title, section.bullets)
        }
        let changes: [Item]
        if let highlight = highlights.first(where: { $0.title == preferred }) ?? highlights.first {
            changes = highlight.bullets.map(Self.item)
        } else {
            changes = sections.flatMap { section -> [Item] in
                if section.title.isEmpty { return section.bullets.map { Self.item($0) } }
                guard let first = section.bullets.first else { return [] }
                return [Item(title: section.title, instruction: Self.plain(first))]
            }
        }
        if changes.isEmpty && notices.isEmpty && !introduction.isEmpty {
            notices.append(Item(title: "", instruction: introduction))
        }
        items = notices + changes.prefix(5)
    }

    private static func item(_ bullet: String) -> Item {
        if bullet.hasPrefix("**"), let end = bullet.dropFirst(2).range(of: "**") {
            let title = String(bullet.dropFirst(2)[..<end.lowerBound])
            let rest = bullet[end.upperBound...].drop(while: { " :：—–-".contains($0) })
            return Item(title: title, instruction: plain(String(rest)))
        }
        return Item(title: "", instruction: plain(bullet))
    }

    private static func plain(_ text: String) -> String {
        // Only render text, never links or images supplied in a release.
        let value = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return value.map { String($0.characters) } ?? text
    }
}
