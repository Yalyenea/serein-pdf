import AppKit
import SereinEPUB

@MainActor
struct EPUBTypography {
    let scale: CGFloat
    let columnWidth: CGFloat
    let height: CGFloat
    private var size: CGFloat { 18 * scale }

    func render(_ excerpt: EPUBExcerpt) -> NSAttributedString {
        let result = NSMutableAttributedString(string: excerpt.text, attributes: attributes(for: []))
        result.beginEditing()
        var styles: [UInt16: [NSAttributedString.Key: Any]] = [:]
        for index in excerpt.runs.indices {
            let run = excerpt.runs[index]
            var range = NSIntersectionRange(run.range, excerpt.range)
            range.location -= excerpt.range.location
            if !run.style.isEmpty {
                let style = styles[run.style.rawValue] ?? attributes(for: run.style)
                styles[run.style.rawValue] = style
                result.addAttributes(style, range: range)
            }
            if run.link != nil {
                result.addAttribute(.link, value: String(index), range: range)
            }
            if let image = run.image, let decoded = excerpt.images[image.path] {
                let attachment = NSTextAttachment()
                let illustration: NSImage
                switch decoded {
                case .success(let bitmap):
                    let ratio = min(1, columnWidth / CGFloat(bitmap.width), max(120, height - 96) / CGFloat(bitmap.height))
                    let imageSize = NSSize(width: max(1, floor(CGFloat(bitmap.width) * ratio)),
                                           height: max(1, floor(CGFloat(bitmap.height) * ratio)))
                    illustration = NSImage(cgImage: bitmap, size: imageSize)
                    illustration.accessibilityDescription = image.alternative
                case .failure:
                    let unavailable = L10n.text("Image unavailable", "图片无法显示")
                    let label = image.alternative.flatMap { $0.isEmpty ? nil : $0 } ?? unavailable
                    illustration = imagePlaceholder(label)
                    result.addAttribute(.toolTip, value: unavailable, range: range)
                }
                attachment.image = illustration
                attachment.bounds = NSRect(origin: .zero, size: illustration.size)
                result.addAttribute(.attachment, value: attachment, range: range)
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.paragraphSpacing = size
                result.addAttribute(.paragraphStyle, value: paragraph, range: range)
            }
        }
        result.endEditing()
        return result
    }

    // Keep one attachment character so a missing image cannot shift links or search results.
    private func imagePlaceholder(_ label: String) -> NSImage {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let caption = NSAttributedString(string: "▧ \(label.prefix(160))", attributes: [
            .font: NSFont.systemFont(ofSize: size * 0.86),
            .foregroundColor: NightModeStyle.pageForegroundColor.withAlphaComponent(0.72),
            .paragraphStyle: paragraph
        ])
        let measured = caption.size()
        let bounds = NSSize(width: min(columnWidth, ceil(measured.width)), height: ceil(measured.height))
        let image = NSImage(size: bounds, flipped: false) { rect in
            caption.draw(in: rect)
            return true
        }
        image.accessibilityDescription = label
        return image
    }

    private func attributes(for style: EPUBStyle) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        let heading = !style.isDisjoint(with: [.h1, .h2, .h3])
        let raised = style.contains(.superscript)
        let lowered = style.contains(.subscript)
        let multiplier: CGFloat = switch true {
        case style.contains(.h1): 1.68
        case style.contains(.h2): 1.38
        case style.contains(.h3): 1.14
        case raised || lowered: 0.74
        case style.contains(.code): 0.88
        default: 1
        }
        let weight: NSFont.Weight = heading || style.contains(.bold) ? .semibold : .regular
        let pointSize = size * multiplier
        var font = style.contains(.code) ? NSFont.monospacedSystemFont(ofSize: pointSize, weight: weight)
                                        : NSFont.systemFont(ofSize: pointSize, weight: weight)
        if !style.contains(.code), !heading,
           let descriptor = font.fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: pointSize) {
            font = serif
        }
        if style.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        paragraph.lineSpacing = size * (heading ? 0.15 : 0.32)
        paragraph.paragraphSpacing = size * (heading ? 1.05 : 0.62)
        if heading { paragraph.paragraphSpacingBefore = size * 0.7 }
        if style.contains(.center) { paragraph.alignment = .center }
        if style.contains(.right) { paragraph.alignment = .right }
        if style.contains(.quote) {
            paragraph.firstLineHeadIndent = size * 1.4
            paragraph.headIndent = size * 1.4
            paragraph.tailIndent = -size
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .paragraphStyle: paragraph, .font: font, .foregroundColor: NightModeStyle.pageForegroundColor,
        ]
        if raised || lowered { attributes[.baselineOffset] = size * (raised ? 0.34 : -0.18) }
        if style.contains(.underline) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }
}
