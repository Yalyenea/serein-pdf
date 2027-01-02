import Foundation
import ImageIO

/// Limit the work handed to the layout engine. A spine item can be an entire novel.
public struct EPUBExcerpt: Sendable {
    private static let textLimit = 16_384
    public let text: String
    public let range: NSRange
    public let runs: ArraySlice<EPUBRun>
    public let images: [String: Result<CGImage, EPUBBookError>]
    public let chapterLength: Int

    public init(chapter: EPUBChapter, at offset: Int, including length: Int = 0, in book: EPUBBook) throws {
        let string = chapter.text as NSString
        let count = string.length
        chapterLength = count
        let target = min(max(0, offset), max(0, count - 1))
        guard length >= 0, length <= Self.textLimit else { throw EPUBBookError.resourceTooLarge }
        guard length == 0 || (offset >= 0 && offset <= count - length) else { throw EPUBBookError.invalidPackage }
        let requiredEnd = target + length
        var start = 0
        var end = 0
        var first = 0
        var last = 0
        repeat {
            try Task.checkCancellation()
            start = end
            end = min(start + Self.textLimit, count)
            if end < count {
                let boundary = string.range(of: "\n", options: .backwards, range: NSRange(location: end - 4096, length: 4096))
                end = boundary.location != NSNotFound ? NSMaxRange(boundary) : NSMaxRange(string.rangeOfComposedCharacterSequence(at: end - 1))
            }
            // A search hit may cross the ordinary layout boundary. Keep it selectable as one range.
            if target < end, requiredEnd > end {
                end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: requiredEnd - 1))
            }
            while first < chapter.runs.count && NSMaxRange(chapter.runs[first].range) <= start { first += 1 }
            last = first
            var images = 0
            while last < chapter.runs.count && chapter.runs[last].range.location < end {
                if chapter.runs[last].image != nil {
                    if images == 3 {
                        end = chapter.runs[last].range.location
                        break
                    }
                    images += 1
                }
                last += 1
            }
        } while end <= target && end < count
        guard end >= requiredEnd else { throw EPUBBookError.resourceTooLarge }

        let range = NSRange(location: start, length: end - start)
        self.range = range
        text = string.substring(with: range)
        runs = chapter.runs[first..<last]
        var decoded: [String: Result<CGImage, EPUBBookError>] = [:]
        for run in runs {
            guard let path = run.image?.path, decoded[path] == nil else { continue }
            try Task.checkCancellation()
            do {
                decoded[path] = .success(try autoreleasepool { try Self.thumbnail(at: path, in: book) })
            } catch let error as EPUBBookError {
                decoded[path] = .failure(error)
            }
        }
        images = decoded
    }

    private static func thumbnail(at path: String, in book: EPUBBook) throws -> CGImage {
        let bytes = try book.archive.data(at: path, limit: 32 << 20)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            throw EPUBBookError.unsupportedFormat
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw EPUBBookError.unsupportedFormat
        }
        return image
    }
}
