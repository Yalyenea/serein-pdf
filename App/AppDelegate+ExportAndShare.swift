import AppKit
import PDFKit
import UniformTypeIdentifiers

private enum SharePayloadKind: Int, CaseIterable {
    case originalPDF
    case fixedPDFCopy
    case cleanPDFCopy
    case highlightsMarkdown

    var title: String {
        switch self {
        case .originalPDF:
            L10n.text("Original PDF", "原始 PDF")
        case .fixedPDFCopy:
            L10n.text("Flattened PDF Copy", "固定批注 PDF 副本")
        case .cleanPDFCopy:
            L10n.text("Clean PDF Copy", "纯净 PDF 副本")
        case .highlightsMarkdown:
            L10n.text("Highlights Markdown", "高亮 Markdown")
        }
    }
}

private enum ShareDocumentError: Error, LocalizedError {
    case noHighlights
    case missingShareAnchor

    var errorDescription: String? {
        switch self {
        case .noHighlights:
            L10n.text("The current PDF has no highlights to share.", "当前 PDF 没有可分享的高亮。")
        case .missingShareAnchor:
            L10n.text("Unable to find a window for the share picker.", "无法找到用于分享的窗口。")
        }
    }
}

extension AppDelegate {
    @objc func mergePDFs(_ sender: Any?) {
        guard let controller = mainWindowController, let parent = controller.window,
              documentStore.activeSession(in: controller.windowID)?.isEPUB != true ||
                documentStore.selectedPDFSessionIDs(in: controller.windowID).count > 1 else { return }
        PDFMergeController.present(in: parent, store: documentStore, windowID: controller.windowID)
    }

    @objc
    func printDocument(_ sender: Any?) {
        guard let controller = mainWindowController,
              controller.finishPDFText(),
              let window = controller.window,
              window.attachedSheet == nil,
              let session = documentStore.activeSession(in: controller.windowID),
              session.isPDF else { return }

        do {
            let document = try documentStore.pdfDocument(for: session.id)
            guard document.isLocked == false, document.allowsPrinting, document.pageCount > 0 else { return }
            guard let operation = document.printOperation(
                for: NSPrintInfo.shared.copy() as? NSPrintInfo,
                scalingMode: .pageScaleDownToFit,
                autoRotate: true
            ) else {
                throw CocoaError(.featureUnsupported)
            }
            operation.jobTitle = session.title
            operation.showsPrintPanel = true
            operation.showsProgressPanel = true
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = L10n.text("Unable to print PDF", "无法打印 PDF")
            alert.beginSheetModal(for: window)
        }
    }

    @objc
    func shareDocument(_ sender: Any?) {
        if let controller = mainWindowController,
           let session = documentStore.activeSession(in: controller.windowID), session.isEPUB {
            do { try presentSharingPicker(items: [session.url], from: controller) }
            catch { presentShareError(error) }
            return
        }
        guard let context = currentPDFShareContext() else { return }
        let document: PDFDocument
        do { document = try documentStore.pdfDocument(for: context.session.id) }
        catch { presentShareError(error); return }
        guard let payload = promptForSharePayload(
            hasHighlights: documentStore.hasHighlights(for: context.session.id), document: document
        ) else { return }
        if payload == .originalPDF, !saveBeforeSharingIfNeeded(context.session) { return }
        if payload == .fixedPDFCopy, document.hasFormFields, !PDFFormCopy.confirm() { return }

        do {
            let items = try shareItems(for: payload, session: context.session)
            try presentSharingPicker(items: items, from: context.controller)
        } catch {
            presentShareError(error)
        }
    }

    @objc
    func exportCleanCopy(_ sender: Any?) {
        exportPDFCopy(.clean)
    }

    @objc func exportFixedCopy(_ sender: Any?) {
        exportPDFCopy(.fixed)
    }

    @objc func exportEditableCopy(_ sender: Any?) {
        exportPDFCopy(.editable)
    }

    private enum CopyKind { case editable, fixed, clean }

    private func exportPDFCopy(_ kind: CopyKind) {
        guard let context = currentPDFShareContext() else { return }
        let session = context.session
        let document: PDFDocument
        do { document = try documentStore.pdfDocument(for: session.id) }
        catch { presentShareError(error); return }
        guard kind == .fixed ? document.canFlattenForSharing : document.canCopyContents else {
            presentShareError(PDFToolError.restricted(session.title))
            return
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        switch kind {
        case .editable:
            panel.nameFieldStringValue = session.url.deletingPathExtension().lastPathComponent + "-edited.pdf"
        case .fixed:
            panel.nameFieldStringValue = fixedCopyFilename(for: session)
            if document.hasFormFields {
                PDFFormCopy.configure(panel)
            } else {
                panel.message = L10n.text("Visible annotations become part of the page in this copy.",
                                          "副本中的可见批注将固定到页面上。")
            }
        case .clean:
            panel.nameFieldStringValue = cleanCopyFilename(for: session)
        }
        panel.allowedContentTypes = [.pdf]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try documentStore.checkPDFOutput(url, sources: [session.url])
            switch kind {
            case .editable:
                try documentStore.editableCopyData(for: session.id).write(to: url, options: .atomic)
            case .fixed:
                try writeFixedCopy(for: session, to: url)
            case .clean:
                try documentStore.writeCleanCopy(for: session.id, to: url)
            }
        } catch {
            presentShareError(error)
        }
    }

    @objc
    func exportHighlights(_ sender: Any?) {
        guard let context = currentHighlightExportContext() else { return }
        guard let format = promptForHighlightExportFormat() else { return }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = HighlightExporter.defaultFilename(
            for: context.documentTitle,
            format: format
        )
        panel.allowedContentTypes = [contentType(for: format)]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try HighlightExporter.export(context.groups, format: format)
            try data.write(to: url)
        } catch {
            presentExportError(error)
        }
    }

    @objc
    func exportAllOpenHighlights(_ sender: Any?) {
        guard let documents = currentAllOpenHighlightExportContext() else { return }
        guard let format = promptForHighlightExportFormat() else { return }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = HighlightExporter.defaultAllOpenFilename(format: format)
        panel.allowedContentTypes = [contentType(for: format)]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try HighlightExporter.exportAllOpen(documents, format: format)
            try data.write(to: url)
        } catch {
            presentExportError(error)
        }
    }

    @objc
    func copyHighlightsMarkdown(_ sender: Any?) {
        guard let context = currentHighlightExportContext() else { return }

        do {
            let data = try HighlightExporter.export(context.groups, format: .markdown)
            guard let string = String(data: data, encoding: .utf8) else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
        } catch {
            presentExportError(error)
        }
    }

    @objc
    func copyCurrentPDFPath(_ sender: Any?) {
        guard let windowID = mainWindowController?.windowID ?? mainWindowControllers.values.first?.windowID,
              let activeSession = documentStore.activeSession(in: windowID),
              activeSession.isBlank == false else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(activeSession.url.path, forType: .string)
    }

    @objc
    func copyCurrentPageAsImage(_ sender: Any?) {
        guard let session = currentPageImageSession(),
              let image = try? documentStore.currentPageImage(for: session.id) else { return }
        PDFPageImageService.copyToPasteboard(image)
    }

    @objc
    func sendContextToCodex(_ sender: Any?) {
        guard appConfiguration.integrations.codexEnabled else { return }
        if let text = mainWindowController?.selectedReaderText {
            openTextInCodex(text)
            return
        }
        sendCurrentPageToCodex()
    }

    func sendCurrentPageToCodex() {
        guard let session = currentPageImageSession() else { return }

        do {
            let image = try documentStore.currentPageImage(for: session.id)
            openPageImageInCodex(
                image,
                pageNumber: session.currentPageIndex + 1,
                documentTitle: session.title
            )
        } catch {
            presentCodexShareError(error)
        }
    }

    @objc
    func sendCurrentPDFToCodex(_ sender: Any?) {
        guard appConfiguration.integrations.codexEnabled,
              let session = currentPublicDocumentSession(), session.isPDF,
              saveBeforeSharingIfNeeded(session) else { return }
        openFilesInCodex([session.url])
    }

    func openTextInCodex(_ text: String) {
        guard appConfiguration.integrations.codexEnabled else { return }
        do {
            try codexShareCoordinator.openText(text)
        } catch {
            presentCodexShareError(error)
        }
    }

    func openPageImageInCodex(_ image: NSImage, pageNumber: Int, windowID: UUID) {
        guard appConfiguration.integrations.codexEnabled else { return }
        guard let session = focusedPDFSession(in: windowID) else { return }
        openPageImageInCodex(image, pageNumber: pageNumber, documentTitle: session.title)
    }

    func openPageImageInCodex(_ image: NSImage, pageNumber: Int, documentTitle: String) {
        do {
            let url = try codexShareCoordinator.writePageImage(
                image,
                documentTitle: documentTitle,
                pageNumber: pageNumber
            )
            openFilesInCodex([url])
        } catch {
            presentCodexShareError(error)
        }
    }

    func openFilesInCodex(_ urls: [URL]) {
        guard appConfiguration.integrations.codexEnabled else { return }
        do {
            try codexShareCoordinator.openFiles(urls) { [weak self] error in
                guard let error else { return }
                self?.presentCodexShareError(error)
            }
        } catch {
            presentCodexShareError(error)
        }
    }

    func currentPageImageSession() -> DocumentSession? {
        guard let windowID = mainWindowController?.windowID ?? mainWindowControllers.values.first?.windowID else {
            return nil
        }
        return focusedPDFSession(in: windowID)
    }

    func focusedPDFSession(in windowID: UUID) -> DocumentSession? {
        guard let session = documentStore.activeSession(in: windowID), session.isPDF else { return nil }
        return session
    }

    func currentPublicDocumentSession() -> DocumentSession? {
        guard let windowID = mainWindowController?.windowID,
              let focusedSession = documentStore.activeSession(in: windowID), !focusedSession.isBlank,
              let publicSessionID = documentStore.publicSessionID(
                forDisplayedSessionID: focusedSession.id,
                in: windowID
              ) else { return nil }
        return documentStore.session(for: publicSessionID)
    }

    func makeOpenWithMenu(for sessionID: UUID, in windowID: UUID) -> NSMenu? {
        guard let publicSessionID = documentStore.publicSessionID(
            forDisplayedSessionID: sessionID,
            in: windowID
        ),
        let session = documentStore.session(for: publicSessionID),
        session.isBlank == false else { return nil }

        let menu = NSMenu(title: L10n.text("Open With", "打开方式"))
        menu.autoenablesItems = false
        populateOpenWithMenu(menu, session: session)
        return menu
    }

    func revealPDFInFinder(for sessionID: UUID, in windowID: UUID) {
        guard let publicSessionID = documentStore.publicSessionID(
            forDisplayedSessionID: sessionID,
            in: windowID
        ),
        let session = documentStore.session(for: publicSessionID),
        session.isBlank == false else { return }
        NSWorkspace.shared.activateFileViewerSelecting([session.url])
    }

    func rebuildOpenWithMenu() {
        menus.openWithMenu.removeAllItems()
        guard let session = currentPublicDocumentSession() else {
            addUnavailableOpenWithItem(to: menus.openWithMenu, title: L10n.text("No Document Open", "未打开文档"))
            return
        }
        populateOpenWithMenu(menus.openWithMenu, session: session)
    }

    func populateOpenWithMenu(_ menu: NSMenu, session: DocumentSession) {
        let applications = externalApplicationService.applications(for: session.url)
        guard applications.isEmpty == false else {
            addUnavailableOpenWithItem(to: menu, title: L10n.text("No Compatible Applications", "没有兼容的应用"))
            return
        }

        for application in applications {
            let item = NSMenuItem(
                title: application.name,
                action: #selector(openPDFWithApplication(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.image = application.icon
            item.representedObject = OpenWithRequest(
                sessionID: session.id,
                applicationURL: application.url
            )
            menu.addItem(item)
        }
    }

    func addUnavailableOpenWithItem(to menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @objc
    func openPDFWithApplication(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? OpenWithRequest,
              let session = documentStore.session(for: request.sessionID),
              saveBeforeOpeningExternallyIfNeeded(session) else { return }

        externalApplicationService.open(
            documentURL: session.url,
            with: request.applicationURL
        ) { [weak self] error in
            guard let error else { return }
            self?.presentExternalApplicationError(error)
        }
    }

    func currentPDFShareContext() -> (controller: MainWindowController, session: DocumentSession)? {
        guard let controller = mainWindowController,
              let id = documentStore.activeSessionID(in: controller.windowID),
              let session = sessionAfterFinishingText(for: id),
              session.isPDF else { return nil }
        return (controller, session)
    }

    func sessionAfterFinishingText(for id: UUID) -> DocumentSession? {
        let owner = documentStore.documentSessionID(for: id)
        guard mainWindowControllers.values.allSatisfy({ $0.finishPDFText(for: owner) }) else { return nil }
        return documentStore.session(for: id)
    }

    func saveBeforeSharingIfNeeded(_ session: DocumentSession) -> Bool {
        saveAnnotationsIfNeeded(
            session,
            title: L10n.text("Save Before Sharing", "分享前保存"),
            message: L10n.text("Save changes to this PDF before sharing the original.", "分享原始 PDF 前，请先保存更改。")
        )
    }

    func saveBeforeOpeningExternallyIfNeeded(_ session: DocumentSession) -> Bool {
        saveAnnotationsIfNeeded(
            session,
            title: L10n.text("Save Before Opening", "打开前保存"),
            message: L10n.text("Save changes to this PDF before opening it in another application.", "用其他应用打开这份 PDF 前，请先保存更改。")
        )
    }

    func saveAnnotationsIfNeeded(
        _ session: DocumentSession,
        title: String,
        message: String
    ) -> Bool {
        guard let session = sessionAfterFinishingText(for: session.id) else { return false }
        guard session.isDirty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.text("Save", "保存"))
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))

        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        do {
            try documentStore.saveAnnotations(for: session.id)
            return true
        } catch {
            presentSaveError(error)
            return false
        }
    }

    private func promptForSharePayload(hasHighlights: Bool, document: PDFDocument) -> SharePayloadKind? {
        let alert = NSAlert()
        alert.messageText = L10n.text("Share", "分享")
        alert.informativeText = L10n.text("Choose what to share.", "选择分享内容。")
        alert.addButton(withTitle: L10n.text("Share", "分享"))
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))

        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
        popUp.autoenablesItems = false
        for payload in SharePayloadKind.allCases {
            popUp.addItem(withTitle: payload.title)
            guard let item = popUp.itemArray.last else { continue }
            item.tag = payload.rawValue
            item.isEnabled = switch payload {
            case .highlightsMarkdown: hasHighlights
            case .originalPDF: true
            case .fixedPDFCopy: document.canFlattenForSharing
            case .cleanPDFCopy: document.canCopyContents
            }
        }
        popUp.selectItem(at: 0)
        alert.accessoryView = popUp

        guard alert.runModal() == .alertFirstButtonReturn,
              let selectedItem = popUp.selectedItem else { return nil }
        return SharePayloadKind(rawValue: selectedItem.tag)
    }

    private func shareItems(for payload: SharePayloadKind, session: DocumentSession) throws -> [Any] {
        switch payload {
        case .originalPDF:
            return [session.url]
        case .fixedPDFCopy:
            let url = try temporaryShareURL(filename: fixedCopyFilename(for: session))
            try writeFixedCopy(for: session, to: url)
            return [url]
        case .cleanPDFCopy:
            let url = try temporaryCleanCopyURL(for: session)
            try documentStore.writeCleanCopy(for: session.id, to: url)
            return [url]
        case .highlightsMarkdown:
            let groups = documentStore.annotationGroups(for: session.id)
            guard groups.isEmpty == false else { throw ShareDocumentError.noHighlights }
            let data = try HighlightExporter.export(groups, format: .markdown)
            guard let markdown = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return [markdown]
        }
    }

    func temporaryCleanCopyURL(for session: DocumentSession) throws -> URL {
        try temporaryShareURL(filename: cleanCopyFilename(for: session))
    }

    private func fixedCopyFilename(for session: DocumentSession) -> String {
        session.url.deletingPathExtension().lastPathComponent + "-shared.pdf"
    }

    private func writeFixedCopy(for session: DocumentSession, to url: URL) throws {
        let doc = try documentStore.pdfDocument(for: session.id)
        try FixedPDFService.data(from: doc, flattenForm: true, rewriteText: session.needsFullTextWrite)
            .write(to: url, options: .atomic)
    }

    private func temporaryShareURL(filename: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SereinShare-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryShareDirectories.append(directory)
        return directory.appendingPathComponent(filename)
    }

    func cleanCopyFilename(for session: DocumentSession) -> String {
        let baseName = session.url.deletingPathExtension().lastPathComponent
        let sanitized = baseName.map { character in
            character == "/" || character == ":" ? "-" : character
        }
        let cleanBaseName = String(sanitized).isEmpty ? L10n.text("Clean Copy", "纯净副本") : String(sanitized)
        return "\(cleanBaseName)-clean.pdf"
    }

    func presentSharingPicker(items: [Any], from controller: MainWindowController) throws {
        guard let view = controller.window?.contentView else {
            throw ShareDocumentError.missingShareAnchor
        }

        let picker = NSSharingServicePicker(items: items)
        sharingServicePicker = picker
        picker.show(
            relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.maxY, width: 1, height: 1),
            of: view,
            preferredEdge: .maxY
        )
    }

    func cleanupTemporaryShareDirectories() {
        for url in temporaryShareDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryShareDirectories.removeAll()
    }


    func presentErrorAlert(_ error: Error, message: String, preferredWindow: NSWindow? = nil) {
        let alert = NSAlert(error: error)
        alert.messageText = message
        if let window = preferredWindow ?? mainWindowController?.window ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func presentOpenError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to open documents", "无法打开文档"))
    }

    func presentCodexShareError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to send to Codex", "无法发送到 Codex"))
    }

    func presentExternalApplicationError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to open document", "无法打开文档"))
    }

    func presentConfigurationError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L10n.text("Failed to load Serein config", "无法载入 Serein 配置")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    func presentConfigurationSaveError(_ error: Error) {
        presentErrorAlert(
            error,
            message: L10n.text("Failed to save Serein settings", "无法保存 Serein 设置"),
            preferredWindow: settingsWindowController?.window
        )
    }

    func presentSaveError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to save annotations", "无法保存批注"))
    }

    func presentExportError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to export highlights", "无法导出高亮"))
    }

    func presentShareError(_ error: Error) {
        presentErrorAlert(error, message: L10n.text("Failed to share or export document", "无法分享或导出文档"))
    }

    func currentHighlightExportContext() -> (documentTitle: String, groups: [DocumentHighlightGroup])? {
        guard let windowID = mainWindowController?.windowID,
              let session = documentStore.activeSession(in: windowID), session.isPDF else { return nil }
        let groups = documentStore.annotationGroups(for: session.id)
        guard groups.isEmpty == false else { return nil }
        return (session.title, groups)
    }

    func currentAllOpenHighlightExportContext() -> [HighlightExporter.DocumentGroups]? {
        guard let windowID = mainWindowController?.windowID else { return nil }
        let documents = documentStore.sessions(in: windowID).compactMap { session -> HighlightExporter.DocumentGroups? in
            guard session.isPDF else { return nil }
            let groups = documentStore.annotationGroups(for: session.id)
            guard groups.isEmpty == false else { return nil }
            return (documentTitle: session.title, groups: groups)
        }
        return documents.isEmpty ? nil : documents
    }

    /// Menu validation must remain metadata-only. An unloaded annotation cache is
    /// treated as potentially containing highlights; the explicit export action
    /// resolves the exact groups after the user chooses it.
    func mayHaveHighlights(_ session: DocumentSession) -> Bool {
        guard session.isPDF else { return false }
        guard session.isAnnotationCacheLoaded else { return true }
        return session.annotationCache.groups.isEmpty == false
    }

    func promptForHighlightExportFormat() -> HighlightExportFormat? {
        let alert = NSAlert()
        alert.messageText = L10n.text("Export Highlights", "导出高亮")
        alert.informativeText = L10n.text("Choose the output format.", "选择输出格式。")
        let buttons: [(String, HighlightExportFormat)] = [
            ("Markdown", .markdown),
            (L10n.text("Plain Text", "纯文本"), .plainText),
            ("JSON", .json),
        ]
        buttons.forEach { alert.addButton(withTitle: $0.0) }
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))

        let response = alert.runModal()
        let index = Int(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        guard buttons.indices.contains(index) else { return nil }
        return buttons[index].1
    }

    func contentType(for format: HighlightExportFormat) -> UTType {
        switch format {
        case .markdown:
            return UTType(filenameExtension: "md") ?? .plainText
        case .plainText:
            return .plainText
        case .json:
            return .json
        }
    }

    func presentAutoSaveErrors(_ errors: [URL: Error]) {
        let sortedFiles = errors.keys.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let fileList = sortedFiles.map(\.lastPathComponent).joined(separator: "\n")

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("Auto-save failed", "自动保存失败")
        alert.informativeText = L10n.text("These PDFs still have unsaved highlights:\n\(fileList)", "以下 PDF 仍有未保存的高亮：\n\(fileList)")
        alert.addButton(withTitle: L10n.text("OK", "好"))

        if let window = mainWindowController?.window ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func presentLibraryMessage(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.text("OK", "好"))

        if let window = mainWindowController?.window ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

}
