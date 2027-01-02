import CoreGraphics

/// Stored reader and navigation history locations use the same document coordinates.
enum ReadingLocation: Codable, Equatable, Sendable {
    case pdf(ReadingPosition)
    case epub(EPUBPosition)

    var pdfPosition: ReadingPosition? {
        if case .pdf(let position) = self { return position }
        return nil
    }

    var epubPosition: EPUBPosition? {
        if case .epub(let position) = self { return position }
        return nil
    }

    // Keep the PDF pageIndex / pointX / pointY record unchanged.
    private enum Keys: String, CodingKey { case chapter }

    init(from decoder: Decoder) throws {
        if try decoder.container(keyedBy: Keys.self).contains(.chapter) {
            self = .epub(try EPUBPosition(from: decoder))
        } else {
            self = .pdf(try ReadingPosition(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .pdf(let position): try position.encode(to: encoder)
        case .epub(let position): try position.encode(to: encoder)
        }
    }
}

struct ReadingPosition: Codable, Hashable, Sendable {
    var pageIndex: Int
    var pointX: CGFloat
    var pointY: CGFloat

    init(pageIndex: Int, point: CGPoint) {
        self.pageIndex = pageIndex
        pointX = point.x
        pointY = point.y
    }

    var point: CGPoint {
        CGPoint(x: pointX, y: pointY)
    }

    static func pageTop(pageIndex: Int, pageBounds: CGRect) -> ReadingPosition {
        ReadingPosition(pageIndex: pageIndex, point: CGPoint(x: pageBounds.minX, y: pageBounds.maxY))
    }

    static func pageBottom(pageIndex: Int, pageBounds: CGRect) -> ReadingPosition {
        ReadingPosition(pageIndex: pageIndex, point: CGPoint(x: pageBounds.minX, y: pageBounds.minY))
    }

    static let zero = ReadingPosition(pageIndex: 0, point: .zero)
}
