import XCTest
@testable import Serein

final class ReleaseNotesTests: XCTestCase {
    func testExtractsMergedNoticeFiltersEngineeringSectionsAndKeepsCodeSpans() {
        let notes = ReleaseNotes(body: """
        ## [0.11.0] - 2026-12-28

        > **Save your work** before updating.
        > Press `⇧⌘Space` to reopen recent files.

        ### Editing
        - Press `⌘E` to edit a PDF.
        - Merge PDFs from selected tabs.
        ### Layout
        - See the [guide](https://example.com) for **Split View**.
        ### Website
        - Updated homepage screenshot.
        ### Development
        - Adjusted CI workflow.
        Install on Apple silicon with macOS 14 or later
        - Download the DMG.
        """)
        XCTAssertEqual(notes.notice, "Save your work before updating. Press ⇧⌘Space to reopen recent files.")
        XCTAssertEqual(notes.items.map(\.instruction), [
            "Press ⌘E to edit a PDF.",
            "See the guide for Split View.",
            "Merge PDFs from selected tabs.",
        ])
        XCTAssertEqual(notes.items.map(\.title), ["Editing", "Layout", "Editing"])
        XCTAssertEqual(notes.items.first?.spans, [
            .init(text: "Press ", isCode: false),
            .init(text: "⌘E", isCode: true),
            .init(text: " to edit a PDF.", isCode: false),
        ])
    }

    func testSelectsLocalizedHighlightsAndKeepsTheInstructions() {
        defer { L10n.configure(.english) }
        let body = """
        ### What’s new
        - **Copy as LaTeX** — Double-click an equation.
        ### 更新亮点
        - **复制为 LaTeX** 双击公式。
        - **空白页** 在「设置 → 通用」调整最近 PDF 条数。
        ### Fixes
        - Other changes
        """
        L10n.configure(.english)
        XCTAssertEqual(ReleaseNotes(body: body).items, [
            .init(title: "Copy as LaTeX", instruction: "Double-click an equation."),
        ])
        L10n.configure(.chinese)
        let items = ReleaseNotes(body: body).items
        XCTAssertEqual(items.map(\.title), ["复制为 LaTeX", "空白页"])
        XCTAssertEqual(items.first?.instruction, "双击公式。")
    }

    func testPlainNotesAndNoBody() {
        XCTAssertNil(ReleaseNotes(body: "").notice)
        XCTAssertTrue(ReleaseNotes(body: "").items.isEmpty)
        XCTAssertEqual(ReleaseNotes(body: "Fix a crash.").items.first?.instruction, "Fix a crash.")
        XCTAssertEqual(ReleaseNotes(body: "- Press `⌘O` to open.\r\n- Keep reading.").items.count, 2)
    }
}
