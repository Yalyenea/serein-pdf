import AppKit
import PDFKit

extension ReaderPDFView {
    private static weak var copyingReader: ReaderPDFView?

    var canCopyAsLaTeX: Bool {
        guard document?.canCopyContents == true, let selection = currentSelection else { return false }
        return HighlightService.selectionContainsText(selection)
    }

    func copyAsLaTeX(_ selection: PDFSelection? = nil, to pasteboard: NSPasteboard = .general) {
        guard let document, document.canCopyContents,
              let captured = (selection ?? currentSelection)?.copy() as? PDFSelection else { return }
        // Split readers share the pasteboard. Two pending requests can see
        // the same changeCount, so cancel the older one at request time.
        Self.copyingReader?.mathCopyTask?.cancel()
        Self.copyingReader = self
        let change = pasteboard.changeCount
        mathCopyTask = Task { [weak self, mathPages] in
            let result = await mathPages.copy(captured, in: document)
            // A new copy, a tab switch or a reload supersedes slow multi-page copies.
            guard let self, !Task.isCancelled, self.document === document,
                  document.canCopyContents, pasteboard.changeCount == change else { return }
            guard let result else { NSSound.beep(); return }
            pasteboard.clearContents()
            guard pasteboard.setString(result.text, forType: .string) else { NSSound.beep(); return }
            onMathCopyCompleted?(result)
        }
    }
}
