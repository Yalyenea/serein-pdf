import AppKit

private enum SearchResultsRow {
    case section(SearchSidebarSection.Heading)
    case match(SearchSidebarMatch)
}

private struct SearchSelectionKey: Equatable {
    let sessionID: UUID
    let matchIndex: Int
}

/// NSTableView asks for row numbers. Keep only the heading positions and share
/// the snapshot's result arrays, even for books with tens of thousands of hits.
private struct SearchResultRows {
    let sections: [SearchSidebarSection]
    let totalMatches: Int
    private let limitRows: Int
    private var headings = IndexSet()

    init(_ snapshot: SearchSnapshot = .empty()) {
        sections = snapshot.sections
        totalMatches = snapshot.totalMatches
        limitRows = snapshot.reachedEPUBLimit ? 1 : 0
        var row = limitRows
        for section in sections {
            headings.insert(row)
            row += section.results.count + 1
        }
    }

    var count: Int { limitRows + sections.count + totalMatches }
    var indices: Range<Int> { 0..<count }

    func isMatch(_ row: Int) -> Bool {
        row >= limitRows && row < count && !headings.contains(row)
    }

    func matchIndex(at row: Int) -> Int? {
        guard isMatch(row) else { return nil }
        return row - limitRows - headings.count(in: 0..<row)
    }

    subscript(row: Int) -> SearchResultsRow {
        guard let header = headings.integerLessThanOrEqualTo(row) else { return .section(.epubLimit) }
        let section = sections[headings.count(in: 0..<header)]
        if row == header { return .section(section.heading) }
        return .match(section.matches[row - header - 1])
    }

    func rowIndex(for key: SearchSelectionKey) -> Int? {
        for (header, section) in zip(headings, sections) where section.sessionID == key.sessionID {
            if let index = section.results.firstIndex(where: { $0.matchIndex == key.matchIndex }) {
                return header + 1 + index
            }
        }
        return nil
    }
}

private final class SearchResultCellView: NSTableCellView {
    private let snippet = NSTextField(wrappingLabelWithString: "")
    private let page = NSTextField(labelWithString: "")
    private let font = NSFont.systemFont(ofSize: 12)
    private var preview: (text: String, range: NSRange)?
    private var renderedWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        snippet.font = font
        snippet.maximumNumberOfLines = 2
        snippet.lineBreakMode = .byWordWrapping
        snippet.cell?.truncatesLastVisibleLine = true
        page.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        addSubview(snippet)
        addSubview(page)
        textField = snippet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ match: SearchSidebarMatch, showsLocation: Bool) {
        let preview = match.result.preview
        self.preview = preview
        page.isHidden = !showsLocation
        switch match.location {
        case .page(let index): page.stringValue = String(index + 1)
        case .chapter(let index): page.stringValue = L10n.text("§ \(index + 1)", "第 \(index + 1) 节")
        }
        page.setAccessibilityLabel(match.location.title)
        page.textColor = NightModeStyle.secondaryTextColor
        toolTip = preview.text
        renderedWidth = 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let preview, bounds.width > 0, renderedWidth != bounds.width else { return }
        renderedWidth = bounds.width
        page.sizeToFit()
        page.setFrameOrigin(NSPoint(x: bounds.maxX - page.frame.width - 8, y: bounds.maxY - page.frame.height - 6))
        let width = max(1, bounds.width - 16 - (page.isHidden ? 0 : page.frame.width + 5))
        // Cap the context before the match so even a narrow sidebar shows the hit on line one.
        let text = preview.text as NSString
        let leading = text.substring(to: preview.range.location)
        let reversed = NSAttributedString(string: String(leading.reversed()), attributes: [.font: font])
        let length = CTTypesetterSuggestLineBreak(CTTypesetterCreateWithAttributedString(reversed), 0, width * 0.56)
        let start = reversed.length - length
        let visible = (start > 0 ? "…" : "") + text.substring(from: start)
        let result = NSMutableAttributedString(string: visible, attributes: [
            .font: font, .foregroundColor: NightModeStyle.primaryTextColor,
        ])
        let range = NSRange(location: length + (start > 0 ? 1 : 0), length: preview.range.length)
        result.addAttributes([
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .backgroundColor: NightModeStyle.highlightColor(for: .pink, appearance: effectiveAppearance)
                .withAlphaComponent(0.28),
        ], range: range)
        snippet.attributedStringValue = result
        let size = snippet.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: bounds.height))
        snippet.frame = NSRect(x: 8, y: floor((bounds.height - size.height) / 2), width: width, height: ceil(size.height))
    }
}

final class SearchResultsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let contentInset: CGFloat = 5

    let documentStore: DocumentStore
    let windowID: UUID
    var onActivateMatch: ((SearchSidebarMatch) -> Void)?
    var onSelectionChanged: ((Int?, Int) -> Void)?

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SearchResultColumn"))
    private var rows = SearchResultRows()
    /// Survives `reloadData` / store churn better than `tableView.selectedRow` alone.
    private var selectedMatchKey: SearchSelectionKey?
    private var displayedSearchSource: SearchSnapshotSource?

    init(documentStore: DocumentStore, windowID: UUID) {
        self.documentStore = documentStore
        self.windowID = windowID
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Search", "搜索")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDocumentStoreDidChange),
            name: .documentStoreDidChange,
            object: documentStore
        )
        rebuildRows()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        syncTableColumnWidth()
    }

    override func loadView() {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        column.isEditable = false
        column.resizingMask = .autoresizingMask
        tableView.style = .plain
        tableView.autoresizingMask = [.width]
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.headerView = nil
        tableView.rowSizeStyle = .small
        tableView.rowHeight = 42
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.focusRingType = .none
        tableView.selectionHighlightStyle = .regular
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.action = #selector(handleRowAction(_:))
        tableView.doubleAction = #selector(ignoreDoubleClick(_:))

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = tableView
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.contentInset),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -Self.contentInset),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        view = container
    }

    func refreshChromeColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.clear.cgColor
            tableView.backgroundColor = .clear
        }
        tableView.reloadData()
        if let selectedMatchKey, let index = rowIndex(for: selectedMatchKey) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
    }

    func selectNextMatch() -> SearchSidebarMatch? {
        selectMatch(offset: 1)
    }

    func selectPreviousMatch() -> SearchSidebarMatch? {
        selectMatch(offset: -1)
    }

    func activateSelectedMatch() -> SearchSidebarMatch? {
        guard let match = selectedMatch() else { return nil }
        onActivateMatch?(match)
        return match
    }

    func selectedMatch() -> SearchSidebarMatch? {
        if let selectedMatchKey,
           let row = rowIndex(for: selectedMatchKey),
           case let .match(match) = rows[row] {
            return match
        }
        guard rows.indices.contains(tableView.selectedRow) else { return nil }
        if case let .match(match) = rows[tableView.selectedRow] {
            return match
        }
        return nil
    }

    func selectionSummary() -> (selectedIndex: Int?, totalMatches: Int) {
        (selectedMatchIndex(), rows.totalMatches)
    }

    @objc
    private func handleDocumentStoreDidChange(_ notification: Notification) {
        guard notification.affects(windowID: windowID) else { return }
        let change = notification.documentStoreChange
        guard change.intersection([.content, .tabs, .search]).isEmpty == false else { return }
        rebuildRows(resultsChanged: change.contains(.search) && change != .all)
    }

    @objc
    private func handleRowAction(_ sender: Any?) {
        _ = activateSelectedMatch()
    }

    @objc
    private func ignoreDoubleClick(_ sender: Any?) {
        // The first click already activated the selected match.
    }

    private func rebuildRows(resultsChanged: Bool = true) {
        guard isViewLoaded else { return }
        documentStore.rebuildSearchIfNeeded(in: windowID)
        let snapshot = documentStore.searchSnapshot(in: windowID)
        guard resultsChanged || displayedSearchSource != snapshot.source else { return }
        displayedSearchSource = snapshot.source
        let previousSelection = selectedMatchKey ?? selectedMatch().map {
            SearchSelectionKey(sessionID: $0.sessionID, matchIndex: $0.matchIndex)
        }
        rows = SearchResultRows(snapshot)
        tableView.reloadData()

        if let previousSelection,
           let row = rowIndex(for: previousSelection) {
            selectedMatchKey = previousSelection
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            notifySelectionChanged()
        } else {
            selectedMatchKey = nil
            if tableView.selectedRow >= 0 {
                tableView.deselectAll(nil)
            }
            notifySelectionChanged()
        }
    }

    private func selectMatch(offset: Int) -> SearchSidebarMatch? {
        guard rows.totalMatches > 0 else { return nil }
        let direction = offset >= 0 ? 1 : -1
        guard let currentRow = currentMatchRow(for: direction) else { return nil }
        if selectedMatchKey == nil, tableView.selectedRow < 0 {
            return selectRow(currentRow)
        }

        var row = currentRow
        for _ in 0..<rows.count {
            row = (row + direction + rows.count) % rows.count
            if rows.isMatch(row) {
                return selectRow(row)
            }
        }
        return nil
    }

    @discardableResult
    private func selectRow(_ row: Int) -> SearchSidebarMatch? {
        guard rows.indices.contains(row),
              case let .match(match) = rows[row] else { return nil }
        selectedMatchKey = SearchSelectionKey(sessionID: match.sessionID, matchIndex: match.matchIndex)
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        notifySelectionChanged()
        return match
    }

    private func currentMatchRow(for direction: Int) -> Int? {
        if let selectedMatchKey, let row = rowIndex(for: selectedMatchKey) {
            return row
        }
        if tableView.selectedRow >= 0 {
            return tableView.selectedRow
        }
        return direction >= 0 ? rows.indices.first(where: rows.isMatch) : rows.count - 1
    }

    private func rowIndex(for key: SearchSelectionKey) -> Int? {
        let row = tableView.selectedRow
        if rows.isMatch(row), case let .match(match) = rows[row],
           match.sessionID == key.sessionID, match.matchIndex == key.matchIndex { return row }
        return rows.rowIndex(for: key)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows.isMatch(row)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard rows.isMatch(row) else { return nil }
        let view = ThemedTableRowView()
        view.selectionCornerRadius = 7
        view.selectionInsets = NSSize(width: 0, height: 1)
        view.enableHover()
        return view
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 24 }
        return rows.isMatch(row) ? 42 : 26
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if rows.indices.contains(tableView.selectedRow),
           case let .match(match) = rows[tableView.selectedRow] {
            selectedMatchKey = SearchSelectionKey(sessionID: match.sessionID, matchIndex: match.matchIndex)
        } else if tableView.selectedRow < 0 {
            // Keep key across reloadData churn; only clear on explicit empty selection
            // when we already have no key-backed match row.
            if selectedMatchKey.flatMap(rowIndex(for:)) == nil {
                selectedMatchKey = nil
            }
        }
        notifySelectionChanged()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case let .section(heading):
            let identifier = NSUserInterfaceItemIdentifier("SearchSectionCell")
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
                ?? makeSectionCell(identifier: identifier)
            cell.textField?.stringValue = heading.title
            cell.textField?.textColor = NightModeStyle.secondaryTextColor
            cell.toolTip = heading.title
            return cell
        case let .match(match):
            let identifier = NSUserInterfaceItemIdentifier("SearchMatchCell")
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? SearchResultCellView
                ?? makeMatchCell(identifier: identifier)
            cell.configure(match, showsLocation: displayedSearchSource?.scope == .allOpen)
            return cell
        }
    }

    private func makeSectionCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private func makeMatchCell(identifier: NSUserInterfaceItemIdentifier) -> SearchResultCellView {
        let cell = SearchResultCellView()
        cell.identifier = identifier
        return cell
    }

    private func notifySelectionChanged() {
        onSelectionChanged?(selectedMatchIndex(), rows.totalMatches)
    }

    private func syncTableColumnWidth() {
        let targetWidth = scrollView.contentSize.width
        guard targetWidth > 0,
              abs(column.width - targetWidth) > 0.5 else { return }
        column.width = targetWidth
    }

    private func selectedMatchIndex() -> Int? {
        let row = selectedMatchKey.flatMap(rowIndex(for:)) ?? tableView.selectedRow
        return rows.matchIndex(at: row)
    }
}
