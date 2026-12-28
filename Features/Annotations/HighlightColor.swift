import AppKit

enum HighlightPalette: CaseIterable, Sendable {
    case normal, rosePineDawn, rosePineMoon

    func color(for color: HighlightColor) -> NSColor {
        let values = color.shades
        let hex: UInt32 = switch self {
        case .normal: values.normal
        case .rosePineDawn: values.dawn
        case .rosePineMoon: values.moon
        }
        let rgb = ThemeRGBComponents(hex: hex)
        return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: HighlightColor.opacity)
    }
}

enum HighlightColor: RawRepresentable, Equatable, Sendable {
    case pink, yellow, green, blue, purple, orange
    case custom(ThemeHexColor)

    static let opacity: CGFloat = 0.44
    static let presets: [HighlightColor] = [.pink, .yellow, .green, .blue, .purple, .orange]
    static let `default`: HighlightColor = .pink

    fileprivate var shades: (normal: UInt32, dawn: UInt32, moon: UInt32) {
        switch self {
        case .pink: (0xF29BB6, 0xE891A8, 0xF080AA)
        case .yellow: (0xF7CF59, 0xEEC350, 0xF1C056)
        case .green: (0x77CFA6, 0x6BBF9D, 0x69D4A8)
        case .blue: (0x82B8F2, 0x79A9E3, 0x7DBCF7)
        case .purple: (0xB49AF2, 0xAA91E2, 0xBB9CF9)
        case .orange: (0xF69E62, 0xE69457, 0xFFA468)
        case .custom(let hex): (hex.value, hex.value, hex.value)
        }
    }

    var rawValue: String {
        switch self {
        case .pink: "pink"
        case .yellow: "yellow"
        case .green: "green"
        case .blue: "blue"
        case .purple: "purple"
        case .orange: "orange"
        case .custom(let value): value.hexString
        }
    }

    init?(rawValue: String) {
        if let preset = Self.presets.first(where: { $0.rawValue == rawValue }) {
            self = preset
        } else if let value = ThemeHexColor(hex: rawValue) {
            self = .custom(value)
        } else {
            return nil
        }
    }

    var nsColor: NSColor { nsColor(in: .normal) }

    func nsColor(in palette: HighlightPalette) -> NSColor { palette.color(for: self) }

    var menuTitle: String {
        switch self {
        case .pink: L10n.text("Pink", "浅粉")
        case .yellow: L10n.text("Yellow", "鹅黄")
        case .green: L10n.text("Green", "薄荷绿")
        case .blue: L10n.text("Blue", "晴蓝")
        case .purple: L10n.text("Purple", "藤紫")
        case .orange: L10n.text("Orange", "杏橙")
        case .custom(let value): value.hexString.uppercased()
        }
    }

    // PDFKit reopens /C separately from the opacity in the appearance stream.
    // Classify by exact sRGB bytes so nearby custom inks remain distinct.
    private static let namedInks: [UInt32: HighlightColor] = {
        var result: [UInt32: HighlightColor] = [:]
        for color in presets {
            let shades = color.shades
            for value in [shades.normal, shades.dawn, shades.moon] { result[value] = color }
        }
        return result
    }()

    init(pdfColor color: NSColor) {
        guard let hex = ThemeHexColor(color: color) else { self = .default; return }
        self = Self.namedInks[hex.value] ?? .custom(hex)
    }
}

struct HighlightPreferences: Equatable, Sendable {
    var colors = HighlightColor.presets
    var selectedIndex = 0
    var current: HighlightColor { colors[selectedIndex] }

    func index(of color: HighlightColor) -> Int? {
        current == color ? selectedIndex : colors.firstIndex(of: color)
    }
}
