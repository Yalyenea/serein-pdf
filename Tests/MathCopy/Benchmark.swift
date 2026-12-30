import Foundation
import PDFKit

/// Run in an optimized, independent process. Use --native for the same traversal and
/// selections without the math engine, so PDFKit and font caches are in both samples.
@main
struct Benchmark {
    struct Record: Encodable {
        let file: String
        let number: Int
        var text = ""
        var recognized = 0
        var preserved = 0
        var issues: [String] = []
        var selectionMS = 0.0
        var coldMS = 0.0
        var repeatMS = 0.0
        var footprint = 0
    }

    static func footprint() throws -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { throw CocoaError(.fileReadUnknown) }
        return Int(info.phys_footprint)
    }

    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

    struct DocumentCopy: Encodable {
        let file: String
        let pages: Int
        let recognized: Int
        let text: String
    }

    /// Use a single PDFKit selection across page boundaries. Keep this process
    /// separate from the cold/warm runs, including the memory control.
    @MainActor
    static func copyDocument(_ document: PDFDocument, file: String) async -> DocumentCopy {
        let selection = PDFSelection(document: document)
        let pages = (0..<document.pageCount).compactMap { i -> PDFSelection? in
            guard let page = document.page(at: i), page.numberOfCharacters > 0 else { return nil }
            return page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
        }
        if !pages.isEmpty { selection.add(pages) }
        let result = await MathPageCache().copy(selection, in: document)
        return DocumentCopy(file: file, pages: selection.pages.count, recognized: result?.recognized ?? 0,
                            text: result?.text ?? "")
    }

    struct Interaction: Encodable {
        let file: String
        var pages = 0
        var unavailable = 0
        var rectangles = 0
        var overlaps = 0
        var incompletePages = 0
        var formulas = 0
        var pointMiss = 0
        var nativeRangeMismatch = 0
        var rangeMismatch = 0
        var dragMismatch = 0
        var reverseMismatch = 0
        var hitTestMS = [Double]()
        var indexMS = [Double]()
        var deferred = 0
    }

    /// Self-consistency only. The independent source comparison is done by score.mjs.
    @MainActor
    static func checkInteraction(_ document: PDFDocument, file: String) async -> Interaction {
        let cache = MathPageCache()
        var result = Interaction(file: file)
        for i in 0..<document.pageCount {
            result.pages += 1
            guard let page = document.page(at: i) else { result.unavailable += 1; continue }
            let start = now()
            let layout = cache.layoutForHitTesting(page)
            result.hitTestMS.append(now() - start)
            if layout == nil { result.deferred += 1 }
            let atSelection = now()
            guard let parsed = await cache.load(page) else {
                result.unavailable += 1
                continue
            }
            if layout?.improvesSelection == true { result.indexMS.append(now() - atSelection) }
            autoreleasepool {
                let layout = parsed.layout
                if let all = layout.slice(from: nil, to: nil) {
                    if all.ids.count != layout.letters.count { result.incompletePages += 1 }
                    result.rectangles += all.rects.count
                    for (n, a) in all.rects.enumerated() {
                        for b in all.rects.prefix(n) {
                            let overlap = a.intersection(b)
                            if overlap.width > 0.001 && overlap.height > 0.001 { result.overlaps += 1 }
                        }
                    }
                } else { result.incompletePages += 1 }
                let positions = layout.lines.indices.flatMap { i in layout.lines[i].runs.indices.map { (i, $0) } }
                for (i, j) in positions {
                    let run = layout.lines[i].runs[j]
                    guard run.tex != nil, !run.ids.isEmpty else { continue }
                    result.formulas += 1
                    let ink = layout.letters[run.ids[run.ids.count / 2]].bounds
                    let point = CGPoint(x: ink.midX, y: ink.midY)
                    let parts = layout.formulaParts(line: i, run: j).map(\.1)
                    let tex = parts.compactMap(\.tex).joined(separator: " ")
                    let ids = IndexSet(parts.flatMap(\.ids))
                    let left = CGPoint(x: parts.first!.bounds.minX - 0.02, y: parts.first!.bounds.midY)
                    let right = CGPoint(x: parts.last!.bounds.maxX + 0.02, y: parts.last!.bounds.midY)
                    if layout.slice(from: left, to: right)?.ids != ids { result.dragMismatch += 1 }
                    if layout.slice(from: right, to: left)?.ids != ids { result.reverseMismatch += 1 }
                    guard let slice = layout.formula(at: point), slice.ids == ids else {
                        result.pointMiss += 1
                        continue
                    }
                    let sel = MathPDFSelection(document: document)
                    let delim = run.display ? "$$" : "$"
                    guard sel.append(slice, of: parsed, on: page) else { result.rangeMismatch += 1; continue }
                    let offsets = MathTextIndex.offsets(of: sel, on: page)
                    let expected = delim + tex + delim
                    if offsets.isEmpty || parsed.copy(offsets).text != expected { result.nativeRangeMismatch += 1 }
                    if parsed.copy(offsets, glyphs: sel.glyphs(on: page)).text != expected { result.rangeMismatch += 1 }
                }
            }
        }
        return result
    }

    @MainActor
    static func main() async throws {
        let encode = JSONEncoder()
        let files = CommandLine.arguments.dropFirst()
        if files.first == "--mathml" {
            let list = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
            FileHandle.standardOutput.write(try encode.encode(list.map { MathML.read($0)?.tex }))
            return
        }
        let mode = files.first
        let native = mode == "--native"
        let paths = native || mode == "--interaction" || mode == "--document" ? files.dropFirst() : files
        let cache = MathPageCache()
        for file in paths {
            guard let document = PDFDocument(url: URL(fileURLWithPath: file)) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file])
            }
            guard document.canCopyContents else {
                throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: file])
            }
            if mode == "--document" {
                let result = await copyDocument(document, file: file)
                print(String(decoding: try encode.encode(result), as: UTF8.self))
                continue
            }
            if mode == "--interaction" {
                let result = await checkInteraction(document, file: file)
                print(String(decoding: try encode.encode(result), as: UTF8.self))
                continue
            }
            for i in 0..<document.pageCount {
                var record = Record(file: file, number: i + 1)
                let t = now()
                if let page = document.page(at: i), page.numberOfCharacters > 0,
                   let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) {
                    record.selectionMS = now() - t
                    if native {
                        record.text = selection.string ?? ""
                    } else {
                        let start = now()
                        let cold = await cache.copy(selection, in: document)
                        record.coldMS = now() - start
                        var warm = [Double]()
                        for _ in 0..<3 {
                            let start = now()
                            let repeatCopy = await cache.copy(selection, in: document)
                            warm.append(now() - start)
                            precondition(repeatCopy?.text == cold?.text, "warm copy changed on \(file) page \(i + 1)")
                        }
                        record.repeatMS = warm.sorted()[1]
                        record.text = cold?.text ?? ""
                        record.recognized = cold?.recognized ?? 0
                        record.preserved = cold?.preserved ?? 0
                        if let parsed = cache.cached(page) {
                            record.issues = parsed.layout.lines.flatMap(\.runs).compactMap { run in
                                guard let issue = run.issue else { return nil }
                                return "\(issue) " + run.ids.prefix(48).map { parsed.layout.letters[$0].text }.joined()
                            }
                        } else { record.issues = ["unavailable"] }
                    }
                } else { record.issues = ["no selection"] }
                record.footprint = try footprint()
                print(String(decoding: try encode.encode(record), as: UTF8.self))
                await Task.yield()
            }
            cache.invalidate(document)
        }
    }
}
