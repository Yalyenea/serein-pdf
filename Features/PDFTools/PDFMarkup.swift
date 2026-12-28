import AppKit
import CoreText
import ImageIO
import PDFKit

extension PDFPage {
    var displayedCropBox: CGRect { bounds(for: .cropBox).applying(transform(for: .cropBox)) }

    func textAnchor(for rect: CGRect) -> CGPoint {
        let t = transform(for: .cropBox)
        let displayed = rect.applying(t)
        return CGPoint(x: displayed.minX, y: displayed.maxY).applying(t.inverted())
    }
}

enum PDFMarkupTool: String, CaseIterable {
    case select, text, image, signature, rectangle, ellipse, arrow, ink

    var label: String {
        switch self {
        case .select: L10n.text("Select and Move", "选择与移动")
        case .text: L10n.text("Add Text", "添加文字")
        case .image: L10n.text("Insert Image…", "插入图片…")
        case .signature: L10n.text("Handwritten Signature…", "手写签名…")
        case .rectangle: L10n.text("Rectangle", "矩形")
        case .ellipse: L10n.text("Ellipse", "椭圆")
        case .arrow: L10n.text("Arrow", "箭头")
        case .ink: L10n.text("Freehand", "自由笔迹")
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .text: "textformat"
        case .image: "photo"
        case .signature: "signature"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .ink: "pencil.tip"
        }
    }

    var subtype: PDFAnnotationSubtype? {
        switch self {
        case .select: nil
        case .text: .freeText
        case .rectangle: .square
        case .ellipse: .circle
        case .arrow: .line
        case .image: .stamp
        case .signature, .ink: .ink
        }
    }

    var keepsAspect: Bool { self == .image || self == .signature || self == .text }
}

struct PDFMarkupStyle {
    static let colors = [
        NSColor(srgbRed: 0.12, green: 0.15, blue: 0.20, alpha: 1),
        NSColor(srgbRed: 0.13, green: 0.31, blue: 0.68, alpha: 1),
        NSColor(srgbRed: 0.03, green: 0.46, blue: 0.41, alpha: 1),
        NSColor(srgbRed: 0.58, green: 0.29, blue: 0.70, alpha: 1),
        NSColor(srgbRed: 0.82, green: 0.21, blue: 0.32, alpha: 1),
        NSColor(srgbRed: 0.89, green: 0.48, blue: 0.06, alpha: 1),
        NSColor.white,
    ]
    var color: NSColor = colors[0]
    var font: NSFont = NSFont(name: "PingFangSC-Regular", size: 16)!
    var lineWidth: CGFloat = 2

    init() {}

    init(mark: PDFAnnotation) {
        if mark.type == "FreeText" {
            color = mark.fontColor ?? color
            if let face = mark.font { font = face }
        } else {
            color = mark.color
            lineWidth = mark.border?.lineWidth ?? lineWidth
        }
    }

    mutating func setSize(_ size: CGFloat) {
        font = NSFontManager.shared.convert(font, toSize: min(144, max(6, size)))
    }
}

extension PDFAnnotation {
    // PDFKit retains /T and /Subtype in both incremental and complete writes.
    // Ink and handwritten signatures share a subtype, but resize differently.
    var markupTool: PDFMarkupTool? {
        if type == "Ink", userName == "Serein Signature" { return .signature }
        guard userName == "Serein" else { return nil }
        return switch type {
        case "FreeText": .text
        case "Stamp": .image
        case "Ink": .ink
        case "Square": .rectangle
        case "Circle": .ellipse
        case "Line": .arrow
        default: nil
        }
    }
}

/// A standard Stamp with a PDF appearance stream. On reopen PDFKit draws the
/// stream itself, including when the original image is no longer on disk.
private final class PDFImageStamp: PDFAnnotation {
    private let image: CGImage
    private let pageToDisplay: CGAffineTransform

    init(_ image: CGImage, bounds: CGRect, pageToDisplay: CGAffineTransform) {
        self.image = image
        self.pageToDisplay = pageToDisplay
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.interpolationQuality = .high
        context.concatenate(pageToDisplay.inverted())
        context.draw(image, in: bounds.applying(pageToDisplay))
        context.restoreGState()
    }
}

@MainActor
enum PDFMarkup {
    static func fitted(_ rect: CGRect, in page: CGRect) -> CGRect {
        let scale = min(1, page.width / max(rect.width, 1), page.height / max(rect.height, 1))
        let size = CGSize(width: rect.width * scale, height: rect.height * scale)
        return CGRect(x: min(max(page.minX, rect.minX), page.maxX - size.width),
                      y: min(max(page.minY, rect.minY), page.maxY - size.height),
                      width: size.width, height: size.height)
    }

    // PDFKit lays out FreeText again when it builds the appearance stream.
    // Shrinking just /Rect can both wrap the text and clip the final lines.
    static func textLayout(_ string: String, font: NSFont, in crop: CGRect) -> (font: NSFont, size: CGSize) {
        func measure(_ face: NSFont) -> CGSize {
            let available = max(1, crop.width - 12)
            let text = NSAttributedString(string: string, attributes: [.font: face])
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            var offset = 0, width: CGFloat = 0, height: CGFloat = 0
            while offset < text.length {
                let count = CTTypesetterSuggestLineBreak(typesetter, offset, available)
                guard count > 0 else { return CGSize(width: crop.width + 1, height: crop.height + 1) }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let advance = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                width = max(width, ceil(advance - CTLineGetTrailingWhitespaceWidth(line)))
                // PDFKit rounds each line's metrics independently. A Latin
                // font can use a taller system font for the Chinese runs.
                height += ceil(max(ascent, face.ascender)) + ceil(max(descent, -face.descender))
                offset += count
                if height + 10 > crop.height { break }
            }
            return CGSize(width: width + 12, height: max(height, ceil(face.ascender - face.descender)) + 10)
        }
        let requested = measure(font)
        guard requested.height > crop.height || requested.width > crop.width else { return (font, requested) }

        // The size picker starts at 6 pt. Automatic fitting may go smaller
        // for pasted text, and the editor shows the applied size.
        var low = 1
        var high = Int(ceil(font.pointSize))
        while high - low > 1 {
            let middle = (low + high) / 2
            let size = measure(NSFontManager.shared.convert(font, toSize: CGFloat(middle)))
            if size.height <= crop.height && size.width <= crop.width {
                low = middle
            } else {
                high = middle
            }
        }
        let face = NSFontManager.shared.convert(font, toSize: CGFloat(low))
        return (face, measure(face))
    }

    static func text(_ string: String, at point: CGPoint, on page: PDFPage, style: PDFMarkupStyle) -> PDFAnnotation {
        let transform = page.transform(for: .cropBox)
        let crop = page.displayedCropBox
        let origin = point.applying(transform)
        let (font, size) = textLayout(string, font: style.font, in: crop)
        let rect = CGRect(origin: CGPoint(x: origin.x, y: origin.y - size.height), size: size)
        let bounds = fitted(rect, in: crop).applying(transform.inverted())
        let mark: PDFAnnotation = page.document?.hasFormFields == true
            ? PDFFormTextAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            : PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        mark.contents = string
        mark.font = font
        mark.fontColor = style.color
        mark.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        mark.border = border
        // PDFKit's incremental writer encodes a leading slash as a PDF name.
        // /DA must be a string or a second edit loses the font, size and ink.
        if let appearance = mark.value(forAnnotationKey: .defaultAppearance) as? String, appearance.hasPrefix("/") {
            mark.setValue(" " + appearance, forAnnotationKey: .defaultAppearance)
        }
        return tag(mark, tool: .text)
    }

    static func readImage(at url: URL) throws -> CGImage {
        // The stamp can outlive its file and remain in undo history. Retain
        // compressed bytes instead of a decoded bitmap for every insertion.
        let data = try Data(contentsOf: url)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { throw PDFToolError.invalidImage }
        let limit = 4096
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        let prepared: CGImageSource
        if max(width, height) > limit || orientation != 1 {
            let transform: [CFString: Any] = [
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: limit,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, transform as CFDictionary),
                  let png = NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:]),
                  let normalized = CGImageSourceCreateWithData(png as CFData, options) else { throw PDFToolError.invalidImage }
            prepared = normalized
        } else {
            prepared = source
        }
        guard let image = CGImageSourceCreateImageAtIndex(prepared, 0, options) else { throw PDFToolError.invalidImage }
        return image
    }

    static func image(_ image: CGImage, centeredAt point: CGPoint, on page: PDFPage) -> PDFAnnotation {
        let crop = page.displayedCropBox
        let transform = page.transform(for: .cropBox)
        let center = point.applying(transform)
        let scale = min(1, crop.width * 0.38 / CGFloat(image.width), crop.height * 0.4 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        let bounds = fitted(rect, in: crop).applying(transform.inverted())
        return tag(PDFImageStamp(image, bounds: bounds, pageToDisplay: transform), tool: .image)
    }

    static func drawing(_ tool: PDFMarkupTool, points: [CGPoint], in page: CGRect, style: PDFMarkupStyle) -> PDFAnnotation? {
        guard let start = points.first, let end = points.last, points.count > 1, let subtype = tool.subtype else { return nil }
        let rect = bounds(of: points)
        let mark: PDFAnnotation
        switch tool {
        case .rectangle, .ellipse:
            guard rect.width >= 3, rect.height >= 3 else { return nil }
            mark = PDFAnnotation(bounds: rect, forType: subtype, withProperties: nil)
        case .arrow:
            guard hypot(end.x - start.x, end.y - start.y) >= 4 else { return nil }
            let margin = style.lineWidth * 4
            let box = rect.insetBy(dx: -margin, dy: -margin).intersection(page)
            mark = PDFAnnotation(bounds: box, forType: subtype, withProperties: nil)
            mark.startPoint = CGPoint(x: start.x - box.minX, y: start.y - box.minY)
            mark.endPoint = CGPoint(x: end.x - box.minX, y: end.y - box.minY)
            mark.endLineStyle = .closedArrow
        case .ink:
            guard max(rect.width, rect.height) >= 1 else { return nil }
            let box = rect.insetBy(dx: -style.lineWidth, dy: -style.lineWidth).intersection(page)
            mark = PDFAnnotation(bounds: box, forType: subtype, withProperties: nil)
            mark.add(path(points, origin: box.origin))
        default:
            return nil
        }
        return stroke(mark, tool: tool, style: style)
    }

    static func signature(_ strokes: [[CGPoint]], centeredAt point: CGPoint, on page: PDFPage,
                          style: PDFMarkupStyle) -> PDFAnnotation? {
        let transform = page.transform(for: .cropBox).inverted()
        let lines = strokes.filter { $0.count > 1 }.map { $0.map { $0.applying(transform) } }
        let points = lines.flatMap { $0 }
        guard !points.isEmpty else { return nil }
        let extent = bounds(of: points)
        let crop = page.displayedCropBox
        let displayed = extent.applying(transform.inverted())
        let scale = min(crop.width * 0.27 / max(1, displayed.width), crop.height * 0.13 / max(1, displayed.height))
        let size = CGSize(width: extent.width * scale + 12, height: extent.height * scale + 12)
        let box = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        let mark = PDFAnnotation(bounds: fitted(box, in: page.bounds(for: .cropBox)), forType: .ink, withProperties: nil)
        for stroke in lines {
            let relative = stroke.map { CGPoint(x: ($0.x - extent.minX) * scale + 6, y: ($0.y - extent.minY) * scale + 6) }
            mark.add(path(relative))
        }
        return stroke(mark, tool: .signature, style: style)
    }

    static func restyled(_ original: PDFAnnotation, bounds: CGRect, style: PDFMarkupStyle) -> PDFAnnotation? {
        guard let tool = original.markupTool, let subtype = tool.subtype, let page = original.page,
              !original.bounds.isEmpty, !bounds.isEmpty else { return nil }
        if tool == .text {
            return text(original.contents ?? "", at: page.textAnchor(for: bounds), on: page, style: style)
        }
        let mark = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
        let sx = bounds.width / original.bounds.width, sy = bounds.height / original.bounds.height
        switch tool {
        case .arrow:
            mark.startPoint = CGPoint(x: original.startPoint.x * sx, y: original.startPoint.y * sy)
            mark.endPoint = CGPoint(x: original.endPoint.x * sx, y: original.endPoint.y * sy)
            mark.endLineStyle = .closedArrow
        case .ink, .signature:
            guard let paths = original.paths, !paths.isEmpty else { return nil }
            for path in paths {
                let copy = path.copy() as! NSBezierPath
                copy.transform(using: AffineTransform(scaleByX: sx, byY: sy))
                mark.add(copy)
            }
        case .rectangle, .ellipse: break
        default: return nil
        }
        return stroke(mark, tool: tool, style: style)
    }

    static func path(_ points: [CGPoint], origin: CGPoint = .zero) -> NSBezierPath {
        let path = NSBezierPath()
        for (i, point) in points.enumerated() {
            let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            if i == 0 { path.move(to: local) } else { path.line(to: local) }
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    private static func stroke(_ mark: PDFAnnotation, tool: PDFMarkupTool, style: PDFMarkupStyle) -> PDFAnnotation {
        let border = PDFBorder()
        border.lineWidth = style.lineWidth
        mark.border = border
        mark.color = style.color
        return tag(mark, tool: tool)
    }

    private static func tag(_ mark: PDFAnnotation, tool: PDFMarkupTool) -> PDFAnnotation {
        mark.userName = tool == .signature ? "Serein Signature" : "Serein"
        mark.shouldPrint = true
        return mark
    }
}
