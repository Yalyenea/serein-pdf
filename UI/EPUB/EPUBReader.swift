import AppKit
import SereinEPUB

/// A pane owns only its visible chapter and bounded piece of typeset text.
final class EPUBReader: NSScrollView, NSTextViewDelegate {
    let textView = EPUBTextView(usingTextLayoutManager: true)
    let sessionID: UUID
    let publication: EPUBPublication
    var onJump: ((EPUBPosition) -> Void)?
    var onNotice: ((String) -> Void)?
    var onStatusChange: (() -> Void)?
    var onTranslate: (() -> Void)?
    private let store: DocumentStore
    private let windowID: UUID
    private var book: EPUBBook?
    private var source: EPUBPublication.Chapter?
    private(set) var excerpt: EPUBExcerpt?
    private(set) var position: EPUBPosition
    private(set) var scale: CGFloat
    private var navigation: Task<Void, Never>?
    private var pendingHistoryPosition: EPUBPosition?
    private var scrollWrite: DispatchWorkItem?
    private var layingOut = false
    private var lastColumnSize = CGSize.zero
    private var consumesGesture = false
    private var lastScrollOrigin: CGFloat = 0

    var chapterCount: Int { book?.paths.count ?? 0 }
    var historyPosition: EPUBPosition { pendingHistoryPosition ?? position }

    init(session: DocumentSession, store: DocumentStore, windowID: UUID) {
        self.sessionID = session.id
        self.store = store
        self.windowID = windowID
        publication = store.publication(for: session)
        position = session.epubPosition ?? .start
        scale = min(2.5, max(0.65, session.zoomScale))
        super.init(frame: .zero)
        borderType = .noBorder
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        verticalScrollElasticity = .none
        textView.isEditable = false
        textView.isSelectable = true
        textView.unregisterDraggedTypes()
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // Resize the column once, after computing margins. Tracking the outer width
        // lets AppKit briefly collapse the document to one screen and lose the anchor.
        textView.autoresizingMask = []
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.delegate = self
        textView.reader = self
        documentView = textView
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
        if session.tabSessionID != nil {
            session.epub?.pendingScrollPosition = { [weak self] in
                guard let self, self.scrollWrite != nil else { return nil }
                return self.visiblePosition()
            }
        }
        refreshTheme()
        go(to: position, recordHistory: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { navigation?.cancel() }

    func detach() {
        flushPosition()
        navigation?.cancel()
        if let state = store.session(for: sessionID)?.epub {
            state.pendingScrollPosition = nil
            state.anchors = [:]
        }
        removeFromSuperview()
    }

    private enum Destination {
        case text(Int)
        case fragment(String)
        case selection(NSRange)
        case end
    }

    func go(to position: EPUBPosition, recordHistory: Bool) {
        load(position.chapter, .text(position.offset), recordHistory: recordHistory)
    }

    func go(to destination: EPUBDestination) {
        load(destination.chapter, destination.fragment.map(Destination.fragment) ?? .text(0))
    }

    func select(chapter: Int, range: NSRange, recordHistory: Bool) {
        load(chapter, .selection(range), recordHistory: recordHistory)
    }

    func goToEnd() {
        if chapterCount > 0 { load(chapterCount - 1, .end) }
    }

    private func load(_ index: Int, _ destination: Destination, recordHistory: Bool = true) {
        flushPosition()
        navigation?.cancel()
        // A second Back/Forward can arrive before the previous chapter has finished loading.
        pendingHistoryPosition = nil
        if !recordHistory, case .text(let offset) = destination {
            pendingHistoryPosition = EPUBPosition(chapter: index, offset: offset)
        }
        navigation = Task { [weak self, open = publication.open] in
            do {
                let book = try await open.value
                try Task.checkCancellation()
                let index = min(max(0, index), book.paths.count - 1)
                guard let read = self?.startChapter(index, in: book) else { return }
                let chapter = try await read.value
                try Task.checkCancellation()
                let offset: Int
                var selection: NSRange?
                switch destination {
                case .text(let value): offset = value
                case .fragment(let fragment):
                    guard let target = chapter.anchors[fragment] else {
                        self?.reportMissingTarget()
                        return
                    }
                    offset = target
                case .selection(let range):
                    offset = range.location
                    selection = range
                case .end: offset = .max
                }
                let excerpt: EPUBExcerpt
                if let visible = self?.excerpt, self?.position.chapter == index,
                   NSLocationInRange(offset, visible.range),
                   (selection?.length ?? 0) <= NSMaxRange(visible.range) - offset {
                    excerpt = visible
                } else {
                    let layout = Task.detached(priority: .userInitiated) { [length = selection?.length ?? 0] in
                        try EPUBExcerpt(chapter: chapter, at: offset, including: length, in: book)
                    }
                    excerpt = try await withTaskCancellationHandler {
                        try await layout.value
                    } onCancel: { layout.cancel() }
                    try Task.checkCancellation()
                }
                self?.display(excerpt, chapter: index, anchors: chapter.anchors, offset: offset,
                              selection: selection, recordHistory: recordHistory)
            } catch {
                if !Task.isCancelled { self?.showError(error, destination: destination, recordHistory: recordHistory) }
            }
        }
    }

    private func startChapter(_ index: Int, in book: EPUBBook) -> Task<EPUBChapter, Error> {
        if self.book == nil {
            self.book = book
            store.setEPUBOutline(book, for: sessionID)
        }
        if let source, source.index == index { return source.load }
        let chapter = publication.chapter(index, in: book)
        source = chapter
        return chapter.load
    }

    private func display(_ excerpt: EPUBExcerpt, chapter: Int, anchors: [String: Int],
                         offset: Int, selection: NSRange?, recordHistory: Bool) {
        navigation = nil
        pendingHistoryPosition = nil
        layingOut = true
        let changed = self.excerpt?.range != excerpt.range || position.chapter != chapter
        let start = excerpt.range.location
        let origin = position
        self.excerpt = excerpt
        position = EPUBPosition(chapter: chapter, offset: min(max(start, offset), NSMaxRange(excerpt.range)))
        let state = store.session(for: sessionID)?.epub
        let anchorsChanged = state?.anchors != anchors
        state?.anchors = anchors
        if changed { typeset() }
        textView.setSelectedRange(selection.map { localRange($0, in: excerpt) } ?? NSRange(location: 0, length: 0))
        if offset == .max {
            textView.scrollToEndOfDocument(nil)
            position = visiblePosition()
        } else {
            reveal(position.offset - start)
        }
        lastScrollOrigin = contentView.bounds.minY
        layingOut = false
        if recordHistory, origin != position { onJump?(origin) }
        let needsAnchorUpdate = anchorsChanged && state?.position == position
        savePosition()
        if needsAnchorUpdate { store.notifyChange(.readingPosition, sessionIDs: [sessionID]) }
        onStatusChange?()
    }

    private func reportMissingTarget() {
        navigation?.cancel()
        navigation = nil
        pendingHistoryPosition = nil
        onNotice?(L10n.text("Link target unavailable", "找不到链接目标"))
    }

    private func showError(_ error: Error, destination: Destination, recordHistory: Bool) {
        navigation = nil
        pendingHistoryPosition = nil
        let message = switch error as? EPUBBookError {
        case .protectedContent: L10n.text("This EPUB is protected by DRM.", "此 EPUB 受 DRM 保护。")
        case .fixedLayout: L10n.text("Fixed-layout EPUBs aren’t supported.", "暂不支持固定版式 EPUB。")
        case .resourceTooLarge: L10n.text("This EPUB resource is too large.", "此 EPUB 中的资源过大。")
        case .unsupportedFormat: L10n.text("Unsupported EPUB content.", "无法显示此 EPUB 中的内容。")
        default: book == nil ? L10n.text("Unable to read this EPUB.", "无法读取此 EPUB。")
            : L10n.text("Unable to read this chapter.", "无法读取本章。")
        }
        if excerpt != nil {
            switch destination {
            case .fragment, .selection:
                onNotice?(message)
                return
            case .text, .end: break
            }
        }
        if let source {
            if recordHistory, source.index != position.chapter { onJump?(position) }
            position = EPUBPosition(chapter: source.index, offset: 0)
            store.session(for: sessionID)?.epub?.anchors = [:]
        }
        excerpt = nil
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        textView.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .paragraphStyle: paragraph,
            .foregroundColor: NightModeStyle.pageForegroundColor
        ]))
        contentView.scroll(to: .zero)
        if source != nil { savePosition() }
        onStatusChange?()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let key = link as? String, let index = Int(key),
              let runs = excerpt?.runs, runs.indices.contains(index), let target = runs[index].link else { return true }
        guard let chapter = book?.index(of: target.path) else {
            reportMissingTarget()
            return true
        }
        go(to: EPUBDestination(chapter: chapter, fragment: target.fragment))
        return true
    }

    func refreshTheme() {
        backgroundColor = NightModeStyle.pageBackgroundColor
        textView.linkTextAttributes = [
            .foregroundColor: NightModeStyle.pageForegroundColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: NightModeStyle.pageForegroundColor.withAlphaComponent(0.44),
        ]
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor,
                                           .foregroundColor: NSColor.selectedTextColor]
        if excerpt?.images.values.contains(where: { if case .failure = $0 { true } else { false } }) == true {
            reflow()
        } else if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttribute(.foregroundColor, value: NightModeStyle.pageForegroundColor,
                                 range: NSRange(location: 0, length: storage.length))
        }
        needsDisplay = true
    }

    func zoom(by factor: CGFloat) {
        flushPosition()
        let next = min(2.5, max(0.65, scale * factor))
        guard abs(next - scale) > 0.001 else { return }
        scale = next
        reflow()
        savePosition()
    }

    override func layout() {
        super.layout()
        guard !layingOut, contentView.bounds.width > 1, contentView.bounds.height > 1,
              lastColumnSize != contentView.bounds.size else { return }
        reflow(fontChanged: false)
    }

    private func reflow(fontChanged: Bool = true) {
        layingOut = true
        flushPosition()
        defer {
            lastScrollOrigin = contentView.bounds.minY
            layingOut = false
        }
        lastColumnSize = contentView.bounds.size
        let column = min(lastColumnSize.width - 2 * min(48, floor(lastColumnSize.width * 0.075)), round(720 * scale))
        let margin = (lastColumnSize.width - column) / 2
        textView.setFrameSize(NSSize(width: lastColumnSize.width, height: textView.frame.height))
        if textView.textContainer?.size.width != column {
            textView.textContainer?.size.width = column
        }
        textView.textContainerInset = CGSize(width: margin, height: min(44, floor(lastColumnSize.height * 0.06)))
        guard let excerpt else { return }
        if fontChanged || !excerpt.images.isEmpty {
            let selection = textView.selectedRange()
            typeset()
            textView.setSelectedRange(selection)
        }
        reveal(position.offset - excerpt.range.location)
    }

    private func typeset() {
        guard let excerpt else { return }
        let width = max(1, contentView.bounds.width - 2 * textView.textContainerInset.width)
        let typography = EPUBTypography(scale: scale, columnWidth: width, height: contentView.bounds.height)
        textView.textStorage?.setAttributedString(typography.render(excerpt))
        highlightMatches()
        textView.layoutSubtreeIfNeeded()
    }

    private func localRange(_ range: NSRange, in excerpt: EPUBExcerpt) -> NSRange {
        let part = NSIntersectionRange(range, excerpt.range)
        guard part.length > 0 else { return NSRange(location: 0, length: 0) }
        return NSRange(location: part.location - excerpt.range.location, length: part.length)
    }

    func highlightMatches() {
        guard let excerpt, let storage = textView.textStorage else { return }
        let matches = store.searchMatches(for: sessionID, in: windowID)
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
        for match in matches where match.location == .chapter(position.chapter) {
            if match.textRange.location >= NSMaxRange(excerpt.range) { break }
            let range = localRange(match.textRange, in: excerpt)
            if range.length > 0 {
                storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.38), range: range)
            }
        }
    }

    private func reveal(_ offset: Int) {
        guard offset > 0, let layout = textView.textLayoutManager,
              let start = layout.location(layout.documentRange.location, offsetBy: offset) else {
            contentView.scroll(to: .zero)
            return
        }
        textView.scrollRangeToVisible(NSRange(location: offset, length: 0))
        layout.enumerateTextSegments(in: NSTextRange(location: start), type: .standard, options: []) { [self] _, rect, _, _ in
            let y = max(0, textView.textContainerOrigin.y + rect.minY - 6)
            contentView.scroll(to: NSPoint(x: 0, y: min(y, maximumScroll)))
            return false
        }
    }

    private var maximumScroll: CGFloat { max(0, textView.frame.height - contentView.bounds.height) }

    private func visiblePosition() -> EPUBPosition {
        guard let excerpt else { return position }
        let origin = textView.textContainerOrigin
        let y = contentView.bounds.minY + 7
        // TextKit can return the final character for a point above its container.
        let index = y <= origin.y ? 0 : textView.characterIndexForInsertion(at: NSPoint(x: origin.x + 1, y: y))
        return EPUBPosition(chapter: position.chapter, offset: excerpt.range.location + min(index, excerpt.range.length))
    }

    @objc private func didScroll() {
        guard !layingOut, excerpt != nil, navigation == nil, contentView.bounds.size == lastColumnSize,
              abs(contentView.bounds.minY - lastScrollOrigin) > 0.5 else { return }
        lastScrollOrigin = contentView.bounds.minY
        scrollWrite?.cancel()
        let write = DispatchWorkItem { [weak self] in self?.flushPosition() }
        scrollWrite = write
        DispatchQueue.main.asyncAfter(deadline: .now() + ReaderViewController.readingPositionWritebackDelay, execute: write)
    }

    func flushPosition() {
        guard let write = scrollWrite else { return }
        write.cancel()
        scrollWrite = nil
        position = visiblePosition()
        savePosition()
    }

    private func savePosition() {
        store.updateEPUBPosition(position, scaleFactor: scale, for: sessionID)
    }

    @discardableResult
    func advance(by fraction: CGFloat) -> Bool {
        guard navigation == nil, chapterCount > 0 else { return false }
        guard let excerpt else { return turnChapter(forward: fraction > 0) }
        let y = contentView.bounds.minY
        let target = min(max(0, y + contentView.bounds.height * fraction), maximumScroll)
        if abs(target - y) > 0.5 {
            contentView.scroll(to: NSPoint(x: 0, y: target))
            return true
        }
        if fraction > 0 {
            let next = NSMaxRange(excerpt.range)
            if next < excerpt.chapterLength {
                load(position.chapter, .text(next), recordHistory: false)
            } else { return turnChapter(forward: true) }
        } else if excerpt.range.location > 0 {
            load(position.chapter, .text(excerpt.range.location - 1), recordHistory: false)
        } else { return turnChapter(forward: false) }
        return true
    }

    private func turnChapter(forward: Bool) -> Bool {
        let next = position.chapter + (forward ? 1 : -1)
        guard (0..<chapterCount).contains(next) else { return false }
        load(next, forward ? .text(0) : .end, recordHistory: false)
        return true
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) { consumesGesture = false }
        if consumesGesture { return }
        let delta = event.scrollingDeltaY
        if event.momentumPhase.isEmpty, abs(delta) > 0.5, abs(delta) > abs(event.scrollingDeltaX),
           (delta < 0 && contentView.bounds.minY >= maximumScroll - 0.5 || delta > 0 && contentView.bounds.minY < 0.5),
           advance(by: delta < 0 ? 1 : -1) {
            consumesGesture = event.hasPreciseScrollingDeltas
            return
        }
        super.scrollWheel(with: event)
    }
}

final class EPUBTextView: NSTextView {
    weak var reader: EPUBReader?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        if selectedRange().length > 0 {
            let item = NSMenuItem(title: ShortcutCommand.translateSelection.menuTitle,
                                  action: #selector(translate(_:)), keyEquivalent: "")
            item.target = self
            menu?.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func translate(_ sender: Any?) { reader?.onTranslate?() }

    override func keyDown(with event: NSEvent) {
        guard let reader, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              event.keyCode == 49 || !event.modifierFlags.contains(.shift) else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 49: reader.advance(by: event.modifierFlags.contains(.shift) ? -0.92 : 0.92)
        case 121, 124: reader.advance(by: 0.92)
        case 116, 123: reader.advance(by: -0.92)
        case 125: reader.advance(by: 0.10)
        case 126: reader.advance(by: -0.10)
        default: super.keyDown(with: event)
        }
    }
}
