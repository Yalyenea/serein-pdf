import AppKit

extension AppDelegate {
    func invokePaletteCommand(_ command: ShortcutCommand, target: CommandPaletteController.Target?) {
        withCommandWindowContext(target?.windowID) {
            if let target, documentStore.activeSessionID(in: target.windowID) != target.sessionID { return }
            if command.contextTarget != nil {
                performContextCommand(command, at: target?.point)
            } else if ShortcutCommand.highlightColors.contains(command) || command == .addComment || command == .removeHighlight {
                performAnnotationCommand(command, at: target?.point)
            } else {
                shortcutHandlerMap()[command]?()
            }
        }
    }

    @objc
    func showCommandPalette(_ sender: Any?) {
        themePaletteController?.dismiss()
        if commandPaletteController?.window?.isVisible == true {
            commandPaletteController?.dismiss(
                restoreParent: commandPaletteController?.window?.isKeyWindow == true
            )
            return
        }

        if commandPaletteController == nil {
            commandPaletteController = CommandPaletteController(
                onInvokeCommand: { [weak self] command, target in
                    self?.invokePaletteCommand(command, target: target)
                },
                onVisibilityChange: { [weak self] _ in
                    self?.refreshMenuShortcuts()
                }
            )
        }
        let targetWindowID = commandPaletteTargetWindowID()
        let target = targetWindowID.flatMap { windowID -> CommandPaletteController.Target? in
            guard let window = mainWindowControllers[windowID]?.window else { return nil }
            return .init(windowID: windowID, sessionID: documentStore.activeSessionID(in: windowID),
                         point: window.mouseLocationOutsideOfEventStream)
        }
        let availableCommands = availableCommandPaletteCommands(targetWindowID: targetWindowID)
        recentFilesPaletteController?.close()
        libraryPaletteController?.close()
        closeOpenTabsPalette()
        (commandPaletteController?.window as? CompactPalettePanel)?.usesGlass = appConfiguration.layout.usesGlass
        commandPaletteController?.show(
            commands: availableCommands.map(\.command),
            bindings: appConfiguration.shortcuts.bindings,
            titles: Dictionary(uniqueKeysWithValues: availableCommands.map { ($0.command, $0.title) }),
            target: target,
            relativeTo: NSApp.keyWindow ?? mainWindowController?.window
        )
    }

    func commandPaletteTargetWindowID() -> UUID? {
        if let keyWindow = NSApp.keyWindow,
           let controller = controller(for: keyWindow) {
            return controller.windowID
        }
        if let mainWindow = NSApp.mainWindow,
           let controller = controller(for: mainWindow) {
            return controller.windowID
        }
        return NSApp.orderedWindows.lazy.compactMap { self.controller(for: $0)?.windowID }.first
    }

    func availableCommandPaletteCommands(
        targetWindowID: UUID?
    ) -> [(command: ShortcutCommand, title: String)] {
        guard let mainMenu = NSApp.mainMenu else { return [] }
        return withCommandWindowContext(targetWindowID) {
            ShortcutCommand.allCases.compactMap { command in
                // Keep the dedicated shortcut visible when it replaces the contextual command.
                if command == .editPDF, mainWindowController?.pdfEditor != nil, appConfiguration.shortcuts.bindings[.finishPDFEditing] != nil { return nil }
                if command == .closeCurrentTab, canPerformContextCommand(.closePane), appConfiguration.shortcuts.bindings[.closePane] != nil { return nil }
                if [.finishPDFEditing, .closePane].contains(command), appConfiguration.shortcuts.bindings[command] == nil { return nil }
                if command.contextTarget != nil {
                    return canPerformContextCommand(command) ? (command, command.menuTitle) : nil
                }
                guard let item = configuredMenuItem(for: command, in: mainMenu),
                      validateMenuItem(item) else { return nil }
                let title = switch command {
                case _ where ShortcutCommand.highlightColors.contains(command):
                    L10n.text("Highlight color ", "高亮颜色 ") + item.title
                case .closeCurrentTab, .sendContextToCodex, .mergePDFs, .editPDF,
                     .zoomIn, .zoomOut, .goToFirstPage, .goToLastPage, .gotoPage:
                    item.title
                default:
                    command.menuTitle
                }
                return (command, title)
            }
        }
    }

    func configuredMenuItem(for command: ShortcutCommand, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.representedObject as? ShortcutCommand == command {
                return item
            }
            if let submenu = item.submenu,
               let match = configuredMenuItem(for: command, in: submenu) {
                return match
            }
        }
        return nil
    }

    @objc
    func showRecentFilesPalette(_ sender: Any?) {
        commandPaletteController?.dismiss(restoreParent: false)
        runRecentFilesCleanupIfNeeded()
        recentFilesPaletteWindowID = mainWindowController?.windowID
        if recentFilesPaletteController == nil {
            recentFilesPaletteController = RecentFilesPaletteController(
                onSplitURL: { [weak self] url, layout in
                    guard let self, let windowID = self.recentFilesPaletteWindowID,
                          let controller = self.mainWindowControllers[windowID] else { return }
                    do {
                        _ = try controller.splitDocument(at: url, layout: layout)
                        self.bringWindowToFront(windowID)
                    } catch { self.presentOpenError(error) }
                },
                onOpenURLs: { [weak self] urls in
                    guard let self else { return }
                    self.openRecentDocuments(urls, preferredWindowID: self.recentFilesPaletteWindowID)
                }
            )
        }
        configurePaletteSplitShortcuts()
        (recentFilesPaletteController?.window as? CompactPalettePanel)?.usesGlass = appConfiguration.layout.usesGlass
        recentFilesPaletteController?.show(
            with: documentStore.recentDocumentURLs,
            relativeTo: mainWindowController?.window
        )
    }

    @objc
    func showLibraryPalette(_ sender: Any?) {
        commandPaletteController?.dismiss(restoreParent: false)
        guard appConfiguration.library.folderURLs.isEmpty == false else {
            presentLibraryMessage(
                title: L10n.text("No PDF library folders", "未设置 PDF 库文件夹"),
                message: L10n.text("Add folders in Settings > Library, then use Cmd+K, Cmd+O again.", "在“设置 > 文档库”中添加文件夹，再按 ⌘K、⌘O。")
            )
            return
        }

        if libraryPaletteController == nil {
            libraryPaletteController = PDFLibraryPaletteController { [weak self] url in
                self?.openRecentDocuments([url])
            }
        }
        (libraryPaletteController?.window as? CompactPalettePanel)?.usesGlass = appConfiguration.layout.usesGlass
        libraryPaletteController?.show(
            folderURLs: appConfiguration.library.folderURLs,
            relativeTo: mainWindowController?.window
        )
    }

    @objc
    func refreshLibraryIndex(_ sender: Any?) {
        libraryPaletteController?.invalidateCatalogCache()
        showLibraryPalette(sender)
    }

    @objc
    func showAllTabs(_ sender: Any?) {
        commandPaletteController?.dismiss(restoreParent: false)
        let currentEvent = NSApp.currentEvent
        let heldControl = currentEvent?.type == .keyDown && currentEvent?.modifierFlags.contains(.control) == true
        let reverse = currentEvent?.modifierFlags.contains(.shift) == true
        if openTabsPaletteController?.window?.isVisible == true {
            if heldControl { openTabsPaletteController?.advance(reverse: reverse) }
            else { closeOpenTabsPalette() }
            return
        }
        guard let controller = mainWindowController else { return }
        let entries = documentStore.recentDocumentEntries(in: controller.windowID)
        guard entries.isEmpty == false else { return }
        openTabsPaletteWindowID = controller.windowID

        if openTabsPaletteController == nil {
            openTabsPaletteController = OpenTabsPaletteController { [weak self] sessionID, layout in
                guard let self, let windowID = self.openTabsPaletteWindowID,
                      self.documentStore.sessions(in: windowID).contains(where: { $0.id == sessionID }) else { return }
                guard let layout else {
                    self.mainWindowControllers[windowID]?.activateDocumentEntry(sessionID)
                    return
                }
                _ = self.mainWindowControllers[windowID]?.splitCurrentPDF(layout: layout, sessionID: sessionID)
            }
        }
        let fingerprint = TabsFingerprint.capture(from: documentStore, windowID: controller.windowID)
        let activeID = fingerprint.activeSessionID
        configurePaletteSplitShortcuts()
        openTabsPaletteController?.usesGlass = appConfiguration.layout.usesGlass
        openTabsPaletteController?.show(
            items: entries.map {
                OpenTabsPaletteItem(
                    session: $0,
                    isActive: $0.id == activeID,
                    paneNumbers: fingerprint.paneNumbers[$0.id] ?? [],
                    focusedPaneNumber: fingerprint.focusedNumber
                )
            },
            activationMode: heldControl ? .heldControl(reverse: reverse) : .explicitSelection,
            relativeTo: controller.window
        )
    }

    func closeOpenTabsPalette() {
        openTabsPaletteController?.close()
        openTabsPaletteWindowID = nil
    }

    func configurePaletteSplitShortcuts() {
        let right = appConfiguration.shortcuts.bindings[.paletteSplitRight]
        let down = appConfiguration.shortcuts.bindings[.paletteSplitDown]
        recentFilesPaletteController?.configureSplitShortcuts(right: right, down: down)
        openTabsPaletteController?.configureSplitShortcuts(right: right, down: down)
    }

}
