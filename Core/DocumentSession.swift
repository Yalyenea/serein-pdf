import Foundation
import PDFKit

enum AnnotationSavePolicy: String, CaseIterable, Equatable, Codable, Sendable {
    case after10Minutes = "after_10_minutes"
    case never

    static let `default`: AnnotationSavePolicy = .after10Minutes

    var autoSaveInterval: TimeInterval? {
        switch self {
        case .after10Minutes: 600
        case .never: nil
        }
    }

    var menuTitle: String {
        switch self {
        case .after10Minutes: L10n.text("Every 10 Minutes", "每 10 分钟")
        case .never: L10n.text("Never", "从不")
        }
    }
}

struct AnnotationAutoSaveJob: Sendable {
    let sessionID: UUID
    let url: URL
    let annotationGeneration: UInt64
    let data: Data
}

struct AnnotationAutoSaveResult: Sendable {
    let job: AnnotationAutoSaveJob
    let stagedURL: URL?
    let errorDescription: String?
}

struct DocumentEditState {
    var hasAnnotationChanges = false
    var dirtySince: Date?
    var pageRevision: UUID?
    private(set) var savedPageRevision: UUID?
    var hasPageChanges: Bool { pageRevision != savedPageRevision }
    var isDirty: Bool { hasAnnotationChanges || hasPageChanges }

    mutating func markSaved() {
        savedPageRevision = pageRevision
        hasAnnotationChanges = false
        dirtySince = nil
    }
}

struct DocumentSession {
    private static let blankURLScheme = "serein-blank"

    let id: UUID
    var url: URL
    private var storedTitle: String?
    var title: String {
        get { storedTitle ?? L10n.text("Untitled", "未命名") }
        set { storedTitle = isBlank && newValue.isEmpty ? nil : newValue }
    }
    var isBlank: Bool
    /// The public tab that owns an additional reading viewport.
    var tabSessionID: UUID? = nil
    var pageCount: Int?
    var currentPageIndex: Int
    var displayMode: ReaderDisplayMode
    var scaleMode: ReaderScaleMode
    var zoomScale: CGFloat
    var overviewPageWidth: CGFloat?
    var isHorizontalPanLocked: Bool
    var lastReadPosition: ReadingPosition
    var needsInitialReadingPosition: Bool
    var outlineTree: [OutlineNode]
    var isOutlineLoaded: Bool
    var firstPagePosition: ReadingPosition?
    var edits: DocumentEditState
    var isDirty: Bool { edits.isDirty }
    var dirtySince: Date? { edits.dirtySince }
    var hasPageChanges: Bool { edits.hasPageChanges }
    var annotationSavePolicy: AnnotationSavePolicy
    var annotationGeneration: UInt64 = 0
    // Stays set for the lifetime of the PDFKit instance, including after autosave.
    var needsFullTextWrite = false
    var undoStack: [DocumentEdit] = []
    var redoStack: [DocumentEdit] = []
    var searchCache: DocumentSearchCache = DocumentSearchCache()
    var annotationCache: DocumentHighlightCache = DocumentHighlightCache()
    var isAnnotationCacheLoaded: Bool
    var fileSnapshot: PDFFileSnapshot?

    init(
        id: UUID = UUID(),
        url: URL,
        title: String? = nil,
        isBlank: Bool = false,
        pdfDocument: PDFDocument? = nil,
        pageCount: Int? = nil,
        currentPageIndex: Int = 0,
        displayMode: ReaderDisplayMode = .singlePageContinuous,
        scaleMode: ReaderScaleMode = .fitWidth,
        zoomScale: CGFloat = 1.0,
        overviewPageWidth: CGFloat? = nil,
        isHorizontalPanLocked: Bool = false,
        lastReadPosition: ReadingPosition? = nil,
        outlineTree: [OutlineNode] = [],
        isOutlineLoaded: Bool = false,
        isDirty: Bool = false,
        dirtySince: Date? = nil,
        annotationSavePolicy: AnnotationSavePolicy = .default,
        annotationCache: DocumentHighlightCache = DocumentHighlightCache(),
        isAnnotationCacheLoaded: Bool = false,
        fileSnapshot: PDFFileSnapshot? = nil
    ) {
        self.id = id
        self.url = url
        self.storedTitle = isBlank ? title : (title ?? url.deletingPathExtension().lastPathComponent)
        self.isBlank = isBlank
        self.pageCount = pageCount ?? pdfDocument?.pageCount
        self.currentPageIndex = currentPageIndex
        self.displayMode = displayMode
        self.scaleMode = scaleMode
        self.zoomScale = zoomScale
        self.overviewPageWidth = overviewPageWidth
        self.isHorizontalPanLocked = isHorizontalPanLocked && !displayMode.usesBookLayout
        self.lastReadPosition = lastReadPosition ?? .zero
        needsInitialReadingPosition = isBlank == false && lastReadPosition == nil
        self.outlineTree = outlineTree
        self.isOutlineLoaded = isOutlineLoaded
        if isBlank {
            firstPagePosition = nil
        } else if let firstPage = pdfDocument?.page(at: 0) {
            firstPagePosition = ReadingPosition.pageTop(
                pageIndex: 0,
                pageBounds: firstPage.bounds(for: .cropBox)
            )
        } else {
            firstPagePosition = nil
        }
        self.edits = DocumentEditState(hasAnnotationChanges: isDirty, dirtySince: dirtySince)
        self.annotationSavePolicy = annotationSavePolicy
        self.annotationCache = annotationCache
        self.isAnnotationCacheLoaded = isAnnotationCacheLoaded
        self.fileSnapshot = isBlank ? nil : (fileSnapshot ?? PDFFileSnapshot(url: url))
    }

    static func blank(
        id: UUID = UUID(),
        title: String? = nil,
        displayMode: ReaderDisplayMode,
        scaleMode: ReaderScaleMode,
        annotationSavePolicy: AnnotationSavePolicy
    ) -> DocumentSession {
        DocumentSession(
            id: id,
            url: URL(string: "\(blankURLScheme)://tab/\(id.uuidString)")!,
            title: title,
            isBlank: true,
            displayMode: displayMode,
            scaleMode: scaleMode,
            annotationSavePolicy: annotationSavePolicy,
            fileSnapshot: nil
        )
    }
}
