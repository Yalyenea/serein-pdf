import AppKit
import os
import PDFKit

/// One off-main rasterization request plus its result slot.
/// `@unchecked Sendable` crosses only the render queue boundary.
final class PDFThumbnailRequest: @unchecked Sendable {
    let pageIndex: Int
    private let pixelSize: NSSize
    private let pointSize: CGSize?
    let generation: Int
    let costBytes: Int

    private struct State {
        var document: PDFDocument?
        var isCancelled = false
        var result: NSImage?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        document: PDFDocument,
        pageIndex: Int,
        pixelSize: NSSize,
        pointSize: CGSize? = nil,
        generation: Int = 0
    ) {
        self.state = OSAllocatedUnfairLock(uncheckedState: State(document: document))
        self.pageIndex = pageIndex
        self.pixelSize = pixelSize
        self.pointSize = pointSize
        self.generation = generation
        self.costBytes = Int(pixelSize.width * pixelSize.height) * 4
    }

    func enqueue(on queue: OperationQueue, priority: Operation.QueuePriority = .normal,
                 completion: @escaping @MainActor @Sendable (PDFThumbnailRequest) -> Void) {
        let operation = BlockOperation { [self] in
            guard !isCancelled else { return }
            let image: NSImage? = autoreleasepool {
                guard let document = takeDocument(), let page = document.page(at: pageIndex) else { return nil }
                return withExtendedLifetime(document) { page.thumbnail(of: pixelSize, for: .cropBox) }
            }
            guard !isCancelled else { return }
            if let image {
                if let pointSize { image.size = pointSize }
                storeResult(image)
            }
            DispatchQueue.main.async { [self] in
                if !isCancelled { completion(self) }
            }
        }
        operation.queuePriority = priority
        queue.addOperation(operation)
    }

    func cancel() {
        state.withLock {
            $0.isCancelled = true
            $0.document = nil
            $0.result = nil
        }
    }

    var isCancelled: Bool {
        state.withLock { $0.isCancelled }
    }

    /// Only an executing rasterization retains the document after cancellation.
    /// Queued tickets release it immediately, even while their queue is busy.
    private func takeDocument() -> PDFDocument? {
        state.withLockUnchecked { state in
            defer { state.document = nil }
            return state.document
        }
    }

    private func storeResult(_ image: NSImage) {
        state.withLock {
            guard $0.isCancelled == false else { return }
            $0.result = image
        }
    }

    func takeResult() -> NSImage? {
        state.withLock { state in
            defer { state.result = nil }
            return state.result
        }
    }
}
