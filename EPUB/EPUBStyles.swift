import Foundation

public struct EPUBStyle: OptionSet, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let h1 = Self(rawValue: 1 << 0)
    public static let h2 = Self(rawValue: 1 << 1)
    public static let h3 = Self(rawValue: 1 << 2)
    public static let bold = Self(rawValue: 1 << 3)
    public static let italic = Self(rawValue: 1 << 4)
    public static let code = Self(rawValue: 1 << 5)
    public static let quote = Self(rawValue: 1 << 6)
    public static let center = Self(rawValue: 1 << 7)
    public static let right = Self(rawValue: 1 << 8)
    public static let superscript = Self(rawValue: 1 << 9)
    public static let `subscript` = Self(rawValue: 1 << 10)
    public static let preformatted = Self(rawValue: 1 << 11)
    public static let strikethrough = Self(rawValue: 1 << 12)
    public static let underline = Self(rawValue: 1 << 13)

    mutating func apply(_ tag: String, attributes: [String: String]) -> Bool {
        guard attributes["hidden"] == nil else { return false }
        switch tag {
        case "script", "style", "template", "title", "desc", "rt", "rp", "rtc": return false
        case "h1": insert(.h1)
        case "h2": insert(.h2)
        case "h3", "h4", "h5", "h6": insert(.h3)
        case "b", "strong", "th": insert(.bold)
        case "i", "em", "cite", "var": insert(.italic)
        case "code", "kbd", "samp", "tt": insert(.code)
        case "pre": formUnion([.code, .preformatted])
        case "blockquote": insert(.quote)
        case "center": insert(.center)
        case "sup": insert(.superscript)
        case "sub": insert(.subscript)
        case "s", "strike", "del": insert(.strikethrough)
        case "u", "ins": insert(.underline)
        default: break
        }

        if let alignment = attributes["align"] { align(alignment.lowercased()) }
        guard let css = attributes["style"] else { return true }
        for declaration in css.lowercased().split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].prefix { $0 != "!" }.trimmingCharacters(in: .whitespacesAndNewlines)
            switch parts[0].trimmingCharacters(in: .whitespacesAndNewlines) {
            case "display" where value == "none": return false
            case "text-align": align(value)
            case "font-style" where value == "italic" || value == "oblique": insert(.italic)
            case "font-style" where value == "normal": remove(.italic)
            case "font-weight" where value == "bold" || (Int(value) ?? 0) >= 600: insert(.bold)
            case "font-weight" where value == "normal": remove(.bold)
            case "white-space" where value == "pre" || value == "pre-wrap": insert(.preformatted)
            case "vertical-align" where value == "super": insert(.superscript)
            case "vertical-align" where value == "sub": insert(.subscript)
            case "text-decoration":
                if value.contains("line-through") { insert(.strikethrough) }
                if value.contains("underline") { insert(.underline) }
            default: break
            }
        }
        return true
    }

    private mutating func align(_ value: String) {
        subtract([.center, .right])
        if value == "center" { insert(.center) }
        if value == "right" || value == "end" { insert(.right) }
    }
}
