import XCTest
@testable import Serein

final class ReleaseNotesTests: XCTestCase {
    func testExtractsInstructionsFromChangelogAndSkipsInstallBoilerplate() {
        let notes = ReleaseNotes(body: """
        ## [0.11.0] - 2026-12-28

        > **Save your work** before updating.

        ### Editing
        - Press `⌘E` to edit a PDF.
        - More details for the full release.
        ### Layout
        - See the [guide](https://example.com) for **Split View**.
        Install on Apple silicon with macOS 14 or later
        - Download the DMG.
        """)
        XCTAssertEqual(notes.items.map(\.instruction), [
            "Save your work before updating.", "Press ⌘E to edit a PDF.", "See the guide for Split View.",
        ])
        XCTAssertEqual(notes.items.suffix(2).map(\.title), ["Editing", "Layout"])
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
        XCTAssertEqual(ReleaseNotes(body: body).items, [.init(title: "Copy as LaTeX", instruction: "Double-click an equation.")])
        L10n.configure(.chinese)
        let items = ReleaseNotes(body: body).items
        XCTAssertEqual(items.map(\.title), ["复制为 LaTeX", "空白页"])
        XCTAssertEqual(items.first?.instruction, "双击公式。")
    }

    func testPlainNotesAndNoBody() {
        XCTAssertTrue(ReleaseNotes(body: "").items.isEmpty)
        XCTAssertEqual(ReleaseNotes(body: "Fix a crash.").items.first?.instruction, "Fix a crash.")
        XCTAssertEqual(ReleaseNotes(body: "- Press `⌘O` to open.\r\n- Keep reading.").items.count, 2)
    }
}
