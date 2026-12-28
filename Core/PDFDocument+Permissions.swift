import PDFKit

extension PDFDocument {
    var canAddAnnotations: Bool { !isLocked && allowsCommenting }
    var canCopyContents: Bool { !isLocked && allowsCopying }
    var canFlattenForSharing: Bool { canCopyContents && allowsPrinting }
    var canAssemblePages: Bool { !isLocked && allowsDocumentAssembly }

    // PDFKit cannot move interactive fields between page trees. Those
    // operations use a flattened copy, while rotation keeps the same pages.
    var canExtractPages: Bool { canCopyContents && (!hasFormFields || allowsPrinting) }
    var canReorderPages: Bool { canAssemblePages && (!hasFormFields || canFlattenForSharing) }
}
