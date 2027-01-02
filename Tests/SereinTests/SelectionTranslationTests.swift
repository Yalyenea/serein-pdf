import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class SelectionTranslationTests: XCTestCase {
    func testTextKitSelectionKeepsOnlyTextAndRestoresPDFAnnotationControls() throws {
        _ = NSApplication.shared
        let view = NSTextView(usingTextLayoutManager: true)
        view.string = "🪶 翻译\u{FFFC}这一句。 inference"
        XCTAssertNil(view.selectedReaderText)
        view.setSelectedRange((view.string as NSString).range(of: "\u{FFFC}"))
        XCTAssertNil(view.selectedReaderText)
        view.setSelectedRange((view.string as NSString).range(of: " 翻译\u{FFFC}这一句。 "))
        XCTAssertEqual(view.selectedReaderText, "翻译 这一句。")
        view.setSelectedRange((view.string as NSString).range(of: "inference"))
        let translation = SelectionTranslation(text: try XCTUnwrap(view.selectedReaderText))
        view.string = ""
        XCTAssertEqual(translation.englishWord, "inference")
        XCTAssertEqual(translation.request.targetLanguage.languageCode?.identifier, "zh")
        translation.complete(translation.request, with: .success("推理"))
        XCTAssertThrowsError(try translation.addAnnotation())

        let content = TranslationPanelContent(frame: .zero)
        content.prepare(for: translation)
        content.display(translation)
        XCTAssertTrue(content.addButton.isHidden)
        XCTAssertTrue(content.copyButton.isEnabled)
        XCTAssertTrue(content.sourceSpeechButton.isEnabled)
        XCTAssertEqual(content.output.string, "推理")

        let pdf = try makeFixture(named: "translation-after-text").translation
        pdf.complete(pdf.request, with: .success("翻译这段文字"))
        content.prepare(for: pdf)
        content.display(pdf)
        XCTAssertFalse(content.addButton.isHidden)
        XCTAssertTrue(content.addButton.isEnabled)
    }

    func testTranslationKeepsOriginalSelectionAfterChangingPageAndDocument() async throws {
        let store = makeIsolatedDocumentStore()
        let first = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "translation-source", pages: ["Translate this passage", "Next page"]
        ))
        let document = try store.pdfDocument(for: first.id)
        let original = try XCTUnwrap(document.findString("Translate this passage", withOptions: []).first)
        let translation = try SelectionTranslation(selection: original, sessionID: first.id, documentStore: store)

        let request = translation.request
        XCTAssertEqual(request.text, "Translate this passage")
        XCTAssertEqual(request.targetLanguage.languageCode?.identifier, "zh")
        // The reader's live selection may change while the translation is in flight.
        original.add(try XCTUnwrap(document.findString("Next page", withOptions: []).first))
        store.updateCurrentPage(index: 1, for: first.id)
        _ = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "other-document", pages: ["Different document"]
        ))
        translation.complete(request, with: .success("翻译这段文字"))
        let other = try XCTUnwrap(store.activeSession)
        XCTAssertNotEqual(other.id, first.id)

        let groupID = try translation.addAnnotation()
        let group = try XCTUnwrap(store.annotationGroups(for: first.id).first { $0.groupID == groupID })
        XCTAssertEqual(group.comment, "翻译这段文字")
        XCTAssertEqual(group.snippet, "Translate this passage")
        XCTAssertEqual(Set(group.records.map(\.pageIndex)), [0])
        XCTAssertTrue(store.annotationGroups(for: other.id).isEmpty)
        XCTAssertEqual(store.session(for: first.id)?.isDirty, true)
        XCTAssertEqual(document.page(at: 1)?.annotations.count, 0)
    }

    func testAddingTranslationPreservesExistingCommentAndIsIdempotentWithSharedUndo() async throws {
        let fixture = try makeFixture(named: "translation-existing-comment")
        let existingRecords = HighlightService.applyHighlight(to: fixture.selection)
        _ = HighlightService.updateComment("Existing note", for: existingRecords)
        fixture.store.noteHighlightsAdded(existingRecords, for: fixture.session.id)
        let existingID = try XCTUnwrap(existingRecords.first?.annotation.userName)
        fixture.translation.complete(fixture.translation.request, with: .success("系统译文"))

        fixture.store.selectHighlightColor(at: 3)
        let addedID = try fixture.translation.addAnnotation()
        XCTAssertEqual(try fixture.translation.addAnnotation(), addedID)
        let groups = fixture.store.annotationGroups(for: fixture.session.id)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first(where: { $0.groupID == existingID })?.comment, "Existing note")
        XCTAssertEqual(groups.first(where: { $0.groupID == existingID })?.color, .pink)
        XCTAssertEqual(groups.first(where: { $0.groupID == addedID })?.color, .blue)
        XCTAssertEqual(groups.first(where: { $0.groupID == addedID })?.comment, "系统译文")
        XCTAssertEqual(fixture.store.session(for: fixture.session.id)?.undoStack.count, 2)

        XCTAssertTrue(fixture.store.undoLastHighlight(for: fixture.session.id))
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.session.id).map(\.groupID), [existingID])
        XCTAssertTrue(fixture.store.redoLastHighlight(for: fixture.session.id))
        XCTAssertEqual(fixture.store.annotationGroups(for: fixture.session.id)
            .first(where: { $0.groupID == addedID })?.comment, "系统译文")
    }

    func testLateResultDoesNotReplaceNewLanguageOrSurviveCancellation() async throws {
        let fixture = try makeFixture(named: "translation-late-result")
        let originalRequest = fixture.translation.request
        let currentRequest = fixture.translation.reverseDirection()
        fixture.translation.complete(originalRequest, with: .success("Stale result"))
        XCTAssertEqual(fixture.translation.state, .translating)
        XCTAssertEqual(fixture.translation.request.targetLanguage.languageCode?.identifier, "en")
        XCTAssertThrowsError(try fixture.translation.addAnnotation())

        fixture.translation.cancel()
        fixture.translation.complete(currentRequest, with: .success("Cancelled result"))
        XCTAssertEqual(fixture.translation.state, .cancelled)
        XCTAssertThrowsError(try fixture.translation.addAnnotation())
        XCTAssertTrue(fixture.store.annotationGroups(for: fixture.session.id).isEmpty)
    }

    func testClosedSourceCannotWriteIntoAnotherDocument() async throws {
        let fixture = try makeFixture(named: "translation-closed-source")
        fixture.translation.complete(fixture.translation.request, with: .success("译文"))
        fixture.store.close(sessionID: fixture.session.id)
        let other = try fixture.store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "translation-new-source", pages: ["Translate this passage"]
        ))

        XCTAssertThrowsError(try fixture.translation.addAnnotation()) { error in
            guard case SelectionTranslationError.sourceDocumentChanged = error else {
                return XCTFail("Expected a closed-source error, got \(error)")
            }
        }
        XCTAssertTrue(fixture.store.annotationGroups(for: other.id).isEmpty)
        XCTAssertEqual(fixture.document.page(at: 0)?.annotations.count, 0)
    }

    func testReloadedSourceRejectsTheOldSelection() async throws {
        let fixture = try makeFixture(named: "translation-reloaded-source")
        fixture.translation.complete(fixture.translation.request, with: .success("译文"))
        _ = try fixture.store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "translation-background", pages: ["Another PDF"]
        ))
        fixture.store.discardCleanBackgroundDocuments()
        let reloaded = try fixture.store.pdfDocument(for: fixture.session.id)
        XCTAssertFalse(reloaded === fixture.document)

        XCTAssertThrowsError(try fixture.translation.addAnnotation()) { error in
            guard case SelectionTranslationError.sourceDocumentChanged = error else {
                return XCTFail("Expected a changed-source error, got \(error)")
            }
        }
        XCTAssertTrue(fixture.store.annotationGroups(for: fixture.session.id).isEmpty)
    }

    func testAnnotationUsesNormalSavePipelineAndEmptyResultsCannotWrite() async throws {
        let fixture = try makeFixture(named: "translation-save")
        fixture.translation.complete(fixture.translation.request, with: .success("  \n"))
        guard case .failed = fixture.translation.state else { return XCTFail("Expected an empty-result error") }
        XCTAssertThrowsError(try fixture.translation.addAnnotation())

        let request = fixture.translation.retry()
        fixture.translation.complete(request, with: .success("保存后的译文"))
        _ = try fixture.translation.addAnnotation()
        XCTAssertEqual(PDFDocument(url: fixture.session.url)?.page(at: 0)?.annotations.count, 0)
        try fixture.store.saveAnnotations(for: fixture.session.id)
        let savedDocument = try XCTUnwrap(PDFDocument(url: fixture.session.url))
        XCTAssertEqual(HighlightService.buildHighlightGroups(in: savedDocument).first?.comment, "保存后的译文")
        XCTAssertEqual(fixture.store.session(for: fixture.session.id)?.isDirty, false)
    }

    func testSourceLanguageIsDetectedWithoutChoosingIt() {
        for (text, expected) in [
            ("Lagrangian duality is fundamental to optimization.", "en"),
            ("拉格朗日对偶性是优化的基础，我们可以通过数学推导理解它的几何意义。", "zh"),
        ] {
            XCTAssertEqual(SelectionTranslation.detectSourceLanguage(of: text)?.languageCode?.identifier, expected)
        }
        XCTAssertNil(SelectionTranslation.detectSourceLanguage(of: "12345 + 67890"))
    }

    func testShortEnglishSelectionsAreNotMistakenForOtherLanguages() {
        for word in ["attention", "kernel", "lemma", "sparse", "prior", "via", "per se", "softmax", "Hessian"] {
            XCTAssertEqual(SelectionTranslation.detectSourceLanguage(of: word)?.languageCode?.identifier, "en", word)
        }
        for (word, expected) in [("机器学习", "zh"), ("學習與推理密切相關。", "zh")] {
            XCTAssertEqual(SelectionTranslation.detectSourceLanguage(of: word)?.languageCode?.identifier, expected, word)
        }
    }

    func testReversingDirectionKeepsOriginalTextAndChangesBothLanguages() throws {
        let fixture = try makeFixture(named: "translation-language")
        let original = fixture.translation.request
        let changed = fixture.translation.reverseDirection()
        XCTAssertNotEqual(changed.id, original.id)
        XCTAssertEqual(changed.text, original.text)
        XCTAssertEqual(changed.sourceLanguage?.languageCode?.identifier, "zh")
        XCTAssertEqual(changed.targetLanguage.languageCode?.identifier, "en")
    }

    func testChineseAndMixedSelectionsAutomaticallyTargetTheOtherLanguage() throws {
        for (text, source, target) in [
            ("学习与推理密切相关。", "zh", "en"),
            ("學習與推理密切相關。", "zh", "en"),
            ("我们使用 attention mechanism 完成推理。", "zh", "en"),
            ("This model uses 注意力 to improve inference.", "en", "zh"),
            ("这是一个 PDF 文档。", "zh", "en"),
        ] {
            let fixture = try makeFixture(named: UUID().uuidString, text: text)
            XCTAssertEqual(fixture.translation.request.sourceLanguage?.languageCode?.identifier, source, text)
            XCTAssertEqual(fixture.translation.request.targetLanguage.languageCode?.identifier, target, text)
        }
        for text in ["12345", "🫧", "日本語を読む", "안녕하세요", "Привет мир"] {
            XCTAssertNil(SelectionTranslation.detectSourceLanguage(of: text), text)
        }
    }

    func testSingleWordModeAndDirectionCorrectionPreserveTheSelection() throws {
        let fixture = try makeFixture(named: "translation-word", text: "inference")
        XCTAssertEqual(fixture.translation.englishWord, "inference")
        let original = fixture.translation.request
        let reversed = fixture.translation.reverseDirection()
        XCTAssertNil(fixture.translation.englishWord)
        XCTAssertEqual(reversed.sourceLanguage?.languageCode?.identifier, "zh")
        XCTAssertEqual(reversed.targetLanguage.languageCode?.identifier, "en")
        fixture.translation.complete(original, with: .success("旧译文"))
        XCTAssertEqual(fixture.translation.state, .translating)
        let restored = fixture.translation.reverseDirection()
        fixture.translation.complete(reversed, with: .success("Old result"))
        XCTAssertEqual(fixture.translation.state, .translating)
        XCTAssertEqual(fixture.translation.englishWord, "inference")
        fixture.translation.complete(restored, with: .success("推理"))
        let groupID = try fixture.translation.addAnnotation()
        let group = try XCTUnwrap(fixture.store.annotationGroups(for: fixture.session.id).first { $0.groupID == groupID })
        XCTAssertEqual(group.snippet, "inference")
        XCTAssertEqual(group.comment, "推理")
    }

    func testRetryPreservesCorrectedDirectionAndIgnoresThePreviousResponse() throws {
        let fixture = try makeFixture(named: "translation-retry")
        let previous = fixture.translation.reverseDirection()
        let retry = fixture.translation.retry()
        XCTAssertNotEqual(previous.id, retry.id)
        XCTAssertEqual(previous.sourceLanguage, retry.sourceLanguage)
        XCTAssertEqual(previous.targetLanguage, retry.targetLanguage)
        XCTAssertEqual(previous.text, retry.text)
        fixture.translation.complete(previous, with: .success("Stale"))
        XCTAssertEqual(fixture.translation.state, .translating)
        fixture.translation.complete(retry, with: .success("Current"))
        XCTAssertEqual(fixture.translation.state, .translated("Current"))
    }

    private func makeFixture(named name: String, text: String = "Translate this passage") throws -> (
        store: DocumentStore, session: DocumentSession, document: PDFDocument,
        selection: PDFSelection, translation: SelectionTranslation
    ) {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: name, pages: [text]
        ))
        let document = try store.pdfDocument(for: session.id)
        let selection = try XCTUnwrap(document.findString(text, withOptions: []).first)
        let translation = try SelectionTranslation(selection: selection, sessionID: session.id, documentStore: store)
        return (store, session, document, selection, translation)
    }
}
