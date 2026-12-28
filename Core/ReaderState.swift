struct ReaderState: Equatable, Sendable {
    var isNightModeEnabled: Bool = false
    var annotationMode: AnnotationMarkupType?

    var isAnnotationModeEnabled: Bool { annotationMode != nil }
}
