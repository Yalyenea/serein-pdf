import AppKit

extension AppDelegate {
    func installMainMenu() {
        let mainMenu = NSMenu()
        mainMenu.addItem(buildApplicationMenuItem())
        mainMenu.addItem(buildFileMenuItem())
        let recentItem = NSMenuItem(title: menus.recentFilesMenu.title, action: nil, keyEquivalent: "")
        recentItem.submenu = menus.recentFilesMenu
        mainMenu.addItem(recentItem)
        mainMenu.addItem(buildTabsMenuItem())
        mainMenu.addItem(buildAnnotateMenuItem())
        mainMenu.addItem(buildToolsMenuItem())
        mainMenu.addItem(buildViewMenuItem())
        mainMenu.addItem(buildNavigateMenuItem())
        mainMenu.addItem(buildWindowMenuItem())
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = menus.windowMenu
    }

    func buildApplicationMenuItem() -> NSMenuItem {
        let appMenuItem = NSMenuItem(title: "Serein", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(
            title: L10n.text("Settings…", "设置…"),
            action: #selector(openSettingsWindow(_:)),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        let commandPaletteItem = NSMenuItem(
            title: L10n.text("Command Palette…", "命令面板…"),
            action: #selector(showCommandPalette(_:)),
            keyEquivalent: ShortcutCommand.commandPaletteShortcut.menuKeyEquivalent
        )
        commandPaletteItem.keyEquivalentModifierMask = ShortcutCommand.commandPaletteShortcut.modifierMask
        commandPaletteItem.target = self
        let librarySettingsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.openLibrarySettings.menuTitle,
            command: .openLibrarySettings,
            action: #selector(openLibrarySettings(_:))
        )
        let shortcutSettingsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.openShortcutSettings.menuTitle,
            command: .openShortcutSettings,
            action: #selector(openShortcutSettings(_:))
        )
        appMenu.addItem(settingsItem)
        appMenu.addItem(commandPaletteItem)
        appMenu.addItem(librarySettingsItem)
        appMenu.addItem(shortcutSettingsItem)
        appMenu.addItem(.separator())
        let checkUpdatesItem = NSMenuItem(
            title: L10n.text("Check for Updates…", "检查更新…"),
            action: #selector(checkForUpdates(_:)),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(
            title: L10n.text("Hide Serein", "隐藏 Serein"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        hideItem.keyEquivalentModifierMask = [.command]
        hideItem.target = NSApp
        let hideOthersItem = NSMenuItem(
            title: L10n.text("Hide Others", "隐藏其他应用"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersItem.target = NSApp
        let showAllItem = NSMenuItem(
            title: L10n.text("Show All", "全部显示"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        showAllItem.target = NSApp
        appMenu.addItem(hideItem)
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(showAllItem)
        appMenu.addItem(.separator())
        let quitItem = appMenu.addItem(
            withTitle: L10n.text("Quit Serein", "退出 Serein"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = NSApp
        for item in makeEditingShortcutItems() {
            appMenu.addItem(item)
        }
        appMenuItem.submenu = appMenu
        return appMenuItem
    }

    func buildFileMenuItem() -> NSMenuItem {
        let fileMenuItem = NSMenuItem(title: L10n.text("File", "文件"), action: nil, keyEquivalent: "")
        let fileMenu = managedMenu(title: L10n.text("File", "文件"))
        let settingsItem = NSMenuItem(
            title: L10n.text("Settings…", "设置…"),
            action: #selector(openSettingsWindow(_:)),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        let newWindowItem = makeConfiguredMenuItem(
            title: ShortcutCommand.newWindow.menuTitle,
            command: .newWindow,
            action: #selector(newWindow(_:))
        )
        let newBlankTabItem = makeConfiguredMenuItem(
            title: ShortcutCommand.newBlankTab.menuTitle,
            command: .newBlankTab,
            action: #selector(newBlankTab(_:))
        )
        let openItem = makeConfiguredMenuItem(
            title: ShortcutCommand.openPDF.menuTitle, command: .openPDF, action: #selector(openDocument(_:))
        )
        let quickOpenRecentItem = makeConfiguredMenuItem(
            title: ShortcutCommand.showRecentFilesPalette.menuTitle,
            command: .showRecentFilesPalette,
            action: #selector(showRecentFilesPalette(_:))
        )
        let openLibraryItem = makeConfiguredMenuItem(
            title: ShortcutCommand.openLibraryPDF.menuTitle,
            command: .openLibraryPDF,
            action: #selector(showLibraryPalette(_:))
        )
        let refreshLibraryItem = makeConfiguredMenuItem(
            title: ShortcutCommand.refreshLibraryIndex.menuTitle,
            command: .refreshLibraryIndex,
            action: #selector(refreshLibraryIndex(_:))
        )
        let openContainingFolderItem = makeConfiguredMenuItem(
            title: ShortcutCommand.openContainingFolder.menuTitle,
            command: .openContainingFolder,
            action: #selector(openContainingFolder(_:))
        )
        let copyCurrentPDFPathItem = makeConfiguredMenuItem(
            title: ShortcutCommand.copyCurrentPDFPath.menuTitle,
            command: .copyCurrentPDFPath,
            action: #selector(copyCurrentPDFPath(_:))
        )
        let copyCurrentPageAsImageItem = makeConfiguredMenuItem(
            title: ShortcutCommand.copyCurrentPageAsImage.menuTitle,
            command: .copyCurrentPageAsImage,
            action: #selector(copyCurrentPageAsImage(_:))
        )
        menus.openWithMenu.autoenablesItems = false
        menus.openWithMenu.delegate = self
        menus.openWithItem.submenu = menus.openWithMenu
        let sendContextToCodexItem = makeConfiguredMenuItem(
            title: ShortcutCommand.sendContextToCodex.menuTitle,
            command: .sendContextToCodex,
            action: #selector(sendContextToCodex(_:))
        )
        let sendCurrentPDFToCodexItem = makeConfiguredMenuItem(
            title: ShortcutCommand.sendCurrentPDFToCodex.menuTitle,
            command: .sendCurrentPDFToCodex,
            action: #selector(sendCurrentPDFToCodex(_:))
        )
        let findItem = makeConfiguredMenuItem(
            title: ShortcutCommand.findInDocument.menuTitle, command: .findInDocument, action: #selector(findInCurrentDocument(_:))
        )
        let findAllOpenItem = makeConfiguredMenuItem(
            title: ShortcutCommand.findAllOpen.menuTitle,
            command: .findAllOpen,
            action: #selector(findInAllOpenDocuments(_:))
        )
        let findNextItem = makeConfiguredMenuItem(
            title: ShortcutCommand.findNextMatch.menuTitle,
            command: .findNextMatch,
            action: #selector(findNextMatchAction(_:))
        )
        let findPreviousItem = makeConfiguredMenuItem(
            title: ShortcutCommand.findPreviousMatch.menuTitle,
            command: .findPreviousMatch,
            action: #selector(findPreviousMatchAction(_:))
        )
        let closeItem = makeConfiguredMenuItem(
            title: L10n.text("Close Current Tab", "关闭当前标签页"),
            command: .closeCurrentTab,
            action: #selector(closeCurrentTab(_:))
        )
        let closeWindowItem = makeConfiguredMenuItem(
            title: ShortcutCommand.closeCurrentWindow.menuTitle,
            command: .closeCurrentWindow,
            action: #selector(closeCurrentWindow(_:))
        )
        let saveAnnotationsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.saveAnnotations.menuTitle,
            command: .saveAnnotations,
            action: #selector(saveAnnotations(_:))
        )
        let shareDocumentItem = makeConfiguredMenuItem(
            title: ShortcutCommand.shareDocument.menuTitle,
            command: .shareDocument,
            action: #selector(shareDocument(_:))
        )
        let exportCleanCopyItem = makeConfiguredMenuItem(
            title: ShortcutCommand.exportCleanCopy.menuTitle,
            command: .exportCleanCopy,
            action: #selector(exportCleanCopy(_:))
        )
        let printDocumentItem = makeConfiguredMenuItem(
            title: ShortcutCommand.printDocument.menuTitle,
            command: .printDocument,
            action: #selector(printDocument(_:))
        )
        let exportHighlightsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.exportHighlights.menuTitle, command: .exportHighlights, action: #selector(exportHighlights(_:))
        )
        let exportAllOpenHighlightsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.exportAllOpenHighlights.menuTitle, command: .exportAllOpenHighlights, action: #selector(exportAllOpenHighlights(_:))
        )
        let copyHighlightsMarkdownItem = makeConfiguredMenuItem(
            title: ShortcutCommand.copyHighlightsMarkdown.menuTitle,
            command: .copyHighlightsMarkdown,
            action: #selector(copyHighlightsMarkdown(_:))
        )
        let reopenClosedItem = makeConfiguredMenuItem(
            title: L10n.text("Reopen Closed Tab", "重新打开已关闭标签页"),
            command: .reopenLastClosed,
            action: #selector(reopenLastClosed(_:))
        )

        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        fileMenu.items = [
            settingsItem,
            .separator(),
            newBlankTabItem,
            newWindowItem,
            openItem,
            makeConfiguredMenuItem(title: ShortcutCommand.mergePDFs.menuTitle, command: .mergePDFs,
                                   action: #selector(mergePDFs(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.organizePages.menuTitle, command: .organizePages,
                                   action: #selector(organizePages(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.editPDF.menuTitle, command: .editPDF, action: #selector(editPDF(_:))),
            quickOpenRecentItem,
            openLibraryItem,
            refreshLibraryItem,
            openContainingFolderItem,
            menus.openWithItem,
            copyCurrentPDFPathItem,
            makeConfiguredMenuItem(title: ShortcutCommand.copyAsLaTeX.menuTitle,
                                   command: .copyAsLaTeX, action: #selector(copyAsLaTeX(_:))),
            copyCurrentPageAsImageItem,
            reopenClosedItem,
            findItem,
            findAllOpenItem,
            findNextItem,
            findPreviousItem,
            saveAnnotationsItem,
            makeConfiguredMenuItem(title: ShortcutCommand.exportEditableCopy.menuTitle, command: .exportEditableCopy,
                                   action: #selector(exportEditableCopy(_:))),
            shareDocumentItem,
            sendContextToCodexItem,
            sendCurrentPDFToCodexItem,
            makeConfiguredMenuItem(title: ShortcutCommand.exportFixedCopy.menuTitle, command: .exportFixedCopy,
                                   action: #selector(exportFixedCopy(_:))),
            exportCleanCopyItem,
            exportHighlightsItem,
            exportAllOpenHighlightsItem,
            copyHighlightsMarkdownItem,
            .separator(),
            printDocumentItem,
            .separator(),
            closeItem,
            closeWindowItem,
        ]
        fileMenuItem.submenu = fileMenu
        return fileMenuItem
    }

    func makeEditingShortcutItems() -> [NSMenuItem] {
        let cutItem = NSMenuItem(title: L10n.text("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        let copyItem = NSMenuItem(title: L10n.text("Copy", "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let pasteItem = NSMenuItem(title: L10n.text("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let selectAllItem = NSMenuItem(title: L10n.text("Select All", "全选"), action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")

        let items = [cutItem, copyItem, pasteItem, selectAllItem]
        for item in items {
            item.keyEquivalentModifierMask = [.command]
            item.target = nil
            // AppKit routes standard editing shortcuts through menu items, even without a visible Edit menu.
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        return items
    }

    func buildTabsMenuItem() -> NSMenuItem {
        let tabsMenuItem = NSMenuItem(title: L10n.text("Tabs", "标签页"), action: nil, keyEquivalent: "")
        let tabsMenu = managedMenu(title: L10n.text("Tabs", "标签页"))
        tabsMenu.items = [
            .sectionHeader(title: L10n.text("Left ⌘1–3 selects a tab", "左 ⌘1–3 切换标签页")),
            makeConfiguredMenuItem(
                title: L10n.text("Previous Tab", "上一个标签页"),
                command: .previousTab,
                action: #selector(activatePreviousTab(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Next Tab", "下一个标签页"),
                command: .nextTab,
                action: #selector(activateNextTab(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.showAllTabs.menuTitle,
                command: .showAllTabs,
                action: #selector(showAllTabs(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleContinuousReading.menuTitle,
                command: .toggleContinuousReading,
                action: #selector(toggleContinuousReading(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: L10n.text("Use Sidebar Tabs", "使用侧栏标签页"),
                command: .useSidebarTabs,
                action: #selector(useSidebarTabs(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Use Titlebar Tabs", "使用标题栏标签页"),
                command: .useTitlebarTabs,
                action: #selector(useTitlebarTabs(_:))
            ),
        ]
        tabsMenuItem.submenu = tabsMenu
        return tabsMenuItem
    }

    func buildAnnotateMenuItem() -> NSMenuItem {
        let annotateMenuItem = NSMenuItem(title: L10n.text("Annotate", "批注"), action: nil, keyEquivalent: "")
        let annotateMenu = managedMenu(title: L10n.text("Annotate", "批注"))
        let markupItems = ShortcutCommand.allCases.compactMap { command in
            command.annotationMarkupType.map { _ in
                makeConfiguredMenuItem(
                    title: command.menuTitle,
                    command: command,
                    action: #selector(applyAnnotationCommand(_:))
                )
            }
        }

        let colors = NSMenuItem(title: L10n.text("Highlight Color", "高亮颜色"), action: nil, keyEquivalent: "")
        colors.submenu = managedMenu(title: colors.title)
        for (index, command) in ShortcutCommand.highlightColors.enumerated() {
            let item = makeConfiguredMenuItem(title: command.menuTitle, command: command, action: #selector(selectHighlightColor(_:)))
            item.tag = index
            colors.submenu?.addItem(item)
        }
        annotateMenu.items = markupItems + [
            makeConfiguredMenuItem(
                title: ShortcutCommand.addComment.menuTitle,
                command: .addComment,
                action: #selector(addOrEditComment(_:))
            ),
            makeConfiguredMenuItem(title: ShortcutCommand.translateSelection.menuTitle,
                                   command: .translateSelection, action: #selector(translateSelection(_:))),
            makeConfiguredMenuItem(
                title: ShortcutCommand.exitHighlightMode.menuTitle,
                command: .exitHighlightMode,
                action: #selector(exitHighlightMode(_:))
            ),
            .separator(),
            colors,
            .separator(),
            makeConfiguredMenuItem(
                title: ShortcutCommand.removeHighlight.menuTitle,
                command: .removeHighlight,
                action: #selector(removeHighlightUnderCursorAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.undoLastHighlight.menuTitle,
                command: .undoLastHighlight,
                action: #selector(undoLastHighlightAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.redoLastHighlight.menuTitle,
                command: .redoLastHighlight,
                action: #selector(redoLastHighlightAction(_:))
            ),
        ]

        annotateMenuItem.submenu = annotateMenu
        return annotateMenuItem
    }

    func buildToolsMenuItem() -> NSMenuItem {
        let tools = NSMenuItem(title: ShortcutSection.pdfTools.title, action: nil, keyEquivalent: "")
        let menu = managedMenu(title: tools.title)
        tools.submenu = menu
        func add(_ command: ShortcutCommand) {
            let item = makeConfiguredMenuItem(title: command.menuTitle, command: command,
                                              action: #selector(performToolAction(_:)))
            if command.shortcutSection == .pdfToolbar { item.image = CommandSurface.toolbarMenu.icon(for: command) }
            menu.addItem(item)
        }
        for tool in PDFMarkupTool.allCases {
            let item = makeConfiguredMenuItem(title: tool.label, command: tool.command, action: #selector(editPDF(_:)))
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add(.editPDFText)
        add(.pdfStyle)
        add(.deletePDFObject)
        menu.addItem(.separator())
        add(.copyArea)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: ShortcutSection.pdfToolbar.title))
        for command in CommandSurface.toolbarMenu.commands {
            if command == .toolbarTop { menu.addItem(.separator()) }
            add(command)
        }
        menu.addItem(.separator())
        add(.openPDFToolsSettings)
        return tools
    }

    func buildViewMenuItem() -> NSMenuItem {
        let viewMenuItem = NSMenuItem(title: L10n.text("View", "显示"), action: nil, keyEquivalent: "")
        let viewMenu = managedMenu(title: L10n.text("View", "显示"))
        let sideBySideSplitItem = makeConfiguredMenuItem(
            title: ShortcutCommand.splitCurrentPDFRight.menuTitle,
            command: .splitCurrentPDFRight,
            action: #selector(splitCurrentPDFRight(_:))
        )
        let stackedSplitItem = makeConfiguredMenuItem(
            title: ShortcutCommand.splitCurrentPDFDown.menuTitle,
            command: .splitCurrentPDFDown,
            action: #selector(splitCurrentPDFDown(_:))
        )

        viewMenu.items = [
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleSeamlessPages.menuTitle,
                command: .toggleSeamlessPages,
                action: #selector(toggleSeamlessPagesAction(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Toggle Document Sidebar", "切换文档侧栏"),
                command: .toggleLeftSidebar,
                action: #selector(toggleLeftSidebar(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Toggle Navigator", "切换导航栏"),
                command: .toggleRightSidebar,
                action: #selector(toggleRightSidebar(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Toggle Night Mode", "切换夜间模式"),
                command: .toggleNightMode,
                action: #selector(toggleNightMode(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleReadingFocus.menuTitle,
                command: .toggleReadingFocus,
                action: #selector(toggleReadingFocusModeAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.adjustReadingFocus.menuTitle,
                command: .adjustReadingFocus,
                action: #selector(showReadingFocusControlsAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleGlobalHorizontalPanLock.menuTitle,
                command: .toggleGlobalHorizontalPanLock,
                action: #selector(toggleGlobalHorizontalPanLockAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleHorizontalPanLock.menuTitle,
                command: .toggleHorizontalPanLock,
                action: #selector(toggleHorizontalPanLockAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.switchCurrentTheme.menuTitle,
                command: .switchCurrentTheme,
                action: #selector(switchCurrentTheme(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: L10n.text("Fit Width", "适应宽度"),
                command: .fitWidth,
                action: #selector(fitReaderToWidth(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.fitTextWidth.menuTitle,
                command: .fitTextWidth,
                action: #selector(fitReaderToTextWidth(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.fitHeight.menuTitle,
                command: .fitHeight,
                action: #selector(fitReaderToHeight(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Zoom In", "放大"),
                command: .zoomIn,
                action: #selector(zoomInReader(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Zoom Out", "缩小"),
                command: .zoomOut,
                action: #selector(zoomOutReader(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.singlePage.menuTitle,
                command: .singlePage,
                action: #selector(useSinglePage(_:))
            ),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.singlePageContinuous.menuTitle,
                command: .singlePageContinuous,
                action: #selector(useSinglePageContinuous(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.twoUp.menuTitle,
                command: .twoUp,
                action: #selector(useTwoUp(_:))
            ),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.twoUpContinuous.menuTitle,
                command: .twoUpContinuous,
                action: #selector(useTwoUpContinuous(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.book.menuTitle,
                command: .book,
                action: #selector(useBook(_:))
            ),
            makeConfiguredMenuItem(
                title: ReaderDisplayMode.bookContinuous.menuTitle,
                command: .bookContinuous,
                action: #selector(useBookContinuous(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleDisplayModeContinuity.menuTitle,
                command: .toggleDisplayModeContinuity,
                action: #selector(toggleDisplayModeContinuity(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: L10n.text("All Pages Overview", "所有页面概览"),
                command: .toggleAllPagesOverview,
                action: #selector(toggleAllPagesOverview(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleDemoMode.menuTitle,
                command: .toggleDemoMode,
                action: #selector(toggleDemoModeAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleImmersiveMode.menuTitle,
                command: .toggleImmersiveMode,
                action: #selector(toggleImmersiveModeAction(_:))
            ),
            sideBySideSplitItem,
            stackedSplitItem,
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleReaderSplit.menuTitle,
                command: .toggleReaderSplit,
                action: #selector(toggleReaderSplitAction(_:))
            ),
            makeConfiguredMenuItem(title: ShortcutCommand.togglePaneZoom.menuTitle,
                                   command: .togglePaneZoom, action: #selector(togglePaneZoom(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.focusPaneLeft.menuTitle,
                                   command: .focusPaneLeft, action: #selector(focusPaneLeft(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.focusPaneDown.menuTitle,
                                   command: .focusPaneDown, action: #selector(focusPaneDown(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.focusPaneUp.menuTitle,
                                   command: .focusPaneUp, action: #selector(focusPaneUp(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.focusPaneRight.menuTitle,
                                   command: .focusPaneRight, action: #selector(focusPaneRight(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.swapPaneLeft.menuTitle,
                                   command: .swapPaneLeft, action: #selector(swapPaneLeft(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.swapPaneDown.menuTitle,
                                   command: .swapPaneDown, action: #selector(swapPaneDown(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.swapPaneUp.menuTitle,
                                   command: .swapPaneUp, action: #selector(swapPaneUp(_:))),
            makeConfiguredMenuItem(title: ShortcutCommand.swapPaneRight.menuTitle,
                                   command: .swapPaneRight, action: #selector(swapPaneRight(_:))),
            makeConfiguredMenuItem(
                title: ShortcutCommand.toggleRightSidebarMode.menuTitle,
                command: .toggleRightSidebarMode,
                action: #selector(toggleRightSidebarModeAction(_:))
            ),
        ]
        viewMenuItem.submenu = viewMenu
        return viewMenuItem
    }

    func buildNavigateMenuItem() -> NSMenuItem {
        let navigateMenuItem = NSMenuItem(title: L10n.text("Navigate", "导航"), action: nil, keyEquivalent: "")
        let navigateMenu = managedMenu(title: L10n.text("Navigate", "导航"))

        navigateMenu.items = [
            makeConfiguredMenuItem(title: ShortcutCommand.quickOutline.menuTitle,
                                   command: .quickOutline, action: #selector(showQuickOutline(_:))),
            makeConfiguredMenuItem(
                title: L10n.text("Next Page", "下一页"),
                command: .pageDown,
                action: #selector(goToNextPageAction(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Previous Page", "上一页"),
                command: .pageUp,
                action: #selector(goToPreviousPageAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.halfPageDown.menuTitle,
                command: .halfPageDown,
                action: #selector(scrollHalfPageDownAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.halfPageUp.menuTitle,
                command: .halfPageUp,
                action: #selector(scrollHalfPageUpAction(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: ShortcutCommand.goToFirstPage.menuTitle,
                command: .goToFirstPage,
                action: #selector(goToFirstPageAction(_:))
            ),
            makeConfiguredMenuItem(
                title: ShortcutCommand.goToLastPage.menuTitle,
                command: .goToLastPage,
                action: #selector(goToLastPageAction(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Go to Page…", "跳转页面…"),
                command: .gotoPage,
                action: #selector(beginPageJump(_:))
            ),
            .separator(),
            makeConfiguredMenuItem(
                title: L10n.text("Back", "后退"),
                command: .navigateBack,
                action: #selector(navigateBackAction(_:))
            ),
            makeConfiguredMenuItem(
                title: L10n.text("Forward", "前进"),
                command: .navigateForward,
                action: #selector(navigateForwardAction(_:))
            ),
        ]

        navigateMenuItem.submenu = navigateMenu
        return navigateMenuItem
    }

    func buildWindowMenuItem() -> NSMenuItem {
        let windowMenuItem = NSMenuItem(title: L10n.text("Window", "窗口"), action: nil, keyEquivalent: "")
        menus.windowMenu.delegate = self
        menus.moveCurrentPDFToWindowMenu.autoenablesItems = false
        menus.moveCurrentPDFToWindowMenu.delegate = self
        menus.moveCurrentPDFToWindowItem.submenu = menus.moveCurrentPDFToWindowMenu
        let minimizeItem = NSMenuItem(
            title: L10n.text("Minimize", "最小化"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        minimizeItem.keyEquivalentModifierMask = [.command]
        minimizeItem.target = nil

        let zoomItem = NSMenuItem(
            title: L10n.text("Zoom", "缩放"),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        zoomItem.target = nil

        let bringAllToFrontItem = NSMenuItem(
            title: L10n.text("Bring All to Front", "前置所有窗口"),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )
        bringAllToFrontItem.target = NSApp
        let mergeAllWindowsItem = makeConfiguredMenuItem(
            title: ShortcutCommand.mergeAllWindows.menuTitle,
            command: .mergeAllWindows,
            action: #selector(mergeAllWindows(_:))
        )
        let moveCurrentPDFItem = makeConfiguredMenuItem(
            title: ShortcutCommand.moveCurrentPDFToNewWindow.menuTitle,
            command: .moveCurrentPDFToNewWindow,
            action: #selector(moveCurrentPDFToNewWindow(_:))
        )

        menus.windowMenu.items = [
            minimizeItem,
            zoomItem,
            .separator(),
            mergeAllWindowsItem,
            menus.moveCurrentPDFToWindowItem,
            moveCurrentPDFItem,
            .separator(),
            bringAllToFrontItem,
        ]
        windowMenuItem.submenu = menus.windowMenu
        return windowMenuItem
    }

    func makeConfiguredMenuItem(
        title: String,
        command: ShortcutCommand,
        action: Selector
    ) -> NSMenuItem {
        let item = NSMenuItem(title: menuTitle(command.toolbarLabel ?? title, for: command), action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = command

        if let shortcut = appConfiguration.shortcuts.bindings[command],
           shouldExposeMenuKeyEquivalent(shortcut, for: command) {
            item.keyEquivalent = shortcut.menuKeyEquivalent
            item.keyEquivalentModifierMask = shortcut.modifierMask
        }

        return item
    }

    func managedMenu(title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        menu.delegate = self
        return menu
    }

    func menuTitle(_ title: String, for command: ShortcutCommand) -> String {
        let side = appConfiguration.shortcuts.bindings[command]?.commandSideLabel
        let hints = [side.map { "\($0) ⌘" }, command.builtInChordDisplay].compactMap { $0 }
        return hints.isEmpty ? title : "\(title) (\(hints.joined(separator: " / ")))"
    }


    func rebuildMoveCurrentPDFToWindowMenu() {
        menus.moveCurrentPDFToWindowMenu.removeAllItems()
        guard let sourceController = mainWindowController,
              let activeSession = documentStore.activeSession(in: sourceController.windowID),
              activeSession.isBlank == false else {
            menus.moveCurrentPDFToWindowItem.isEnabled = false
            addUnavailableWindowMoveItem(title: L10n.text("No Document to Move", "没有可移动的文档"))
            return
        }

        let windowIDs = documentStore.windowIDs()
        let destinations = windowIDs.filter { $0 != sourceController.windowID }
        menus.moveCurrentPDFToWindowItem.isEnabled = destinations.isEmpty == false
        guard destinations.isEmpty == false else {
            addUnavailableWindowMoveItem(title: L10n.text("No Other Windows", "没有其他窗口"))
            return
        }

        for destinationWindowID in destinations {
            let windowNumber = (windowIDs.firstIndex(of: destinationWindowID) ?? 0) + 1
            let destinationTitle = documentStore.activeSession(in: destinationWindowID)
                .flatMap { $0.isBlank ? nil : $0.title }
                ?? L10n.text("Empty Window", "空窗口")
            let item = NSMenuItem(
                title: L10n.text("Window \(windowNumber): \(destinationTitle)", "窗口 \(windowNumber)：\(destinationTitle)"),
                action: #selector(moveCurrentPDFToExistingWindow(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = destinationWindowID.uuidString
            menus.moveCurrentPDFToWindowMenu.addItem(item)
        }
    }

    func addUnavailableWindowMoveItem(title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menus.moveCurrentPDFToWindowMenu.addItem(item)
    }


    func updateRecentFilesMenu() {
        let recentDocumentURLs = documentStore.recentDocumentURLs
        guard displayedRecentDocumentURLs != recentDocumentURLs else { return }
        displayedRecentDocumentURLs = recentDocumentURLs
        menus.recentFilesMenu.removeAllItems()

        if recentDocumentURLs.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.text("No Recent Files", "没有最近文件"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menus.recentFilesMenu.addItem(emptyItem)
            return
        }

        for url in recentDocumentURLs {
            let item = NSMenuItem(
                title: url.deletingPathExtension().lastPathComponent,
                action: #selector(openRecentDocument(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.toolTip = url.path
            item.representedObject = url
            menus.recentFilesMenu.addItem(item)
        }
    }


    func refreshMenuShortcuts() {
        configurePaletteSplitShortcuts()
        guard let menu = NSApp.mainMenu else { return }
        refreshMenuShortcuts(in: menu)
        refreshManagedMenuState(in: menu)
    }

    func shouldExposeMenuKeyEquivalent(_ shortcut: KeyboardShortcut, for command: ShortcutCommand) -> Bool {
        // A disabled menu equivalent still consumes native Control editing keys.
        if ReaderShortcutsController.windowRoutedCommands.contains(command),
           controller(for: NSApp.keyWindow) == nil {
            return false
        }
        guard commandPaletteController?.window?.isVisible == true else { return true }
        return ShortcutCommand.allCases.contains { command in
            command.builtInShortcutSequence?.strokes.last == shortcut
        } == false
    }

    func refreshMenuShortcuts(in menu: NSMenu) {
        for item in menu.items {
            if let command = item.representedObject as? ShortcutCommand {
                if item.action != #selector(selectHighlightColor(_:)) {
                    item.title = menuTitle(command.toolbarLabel ?? command.menuTitle, for: command)
                }
                if let shortcut = appConfiguration.shortcuts.bindings[command],
                   shouldExposeMenuKeyEquivalent(shortcut, for: command) {
                    item.keyEquivalent = shortcut.menuKeyEquivalent
                    item.keyEquivalentModifierMask = shortcut.modifierMask
                } else {
                    item.keyEquivalent = ""
                    item.keyEquivalentModifierMask = []
                }
            }

            if let submenu = item.submenu {
                refreshMenuShortcuts(in: submenu)
            }
        }
    }

    func refreshManagedMenuState() {
        guard let menu = NSApp.mainMenu else { return }
        refreshManagedMenuState(in: menu)
    }

    func refreshManagedMenuState(in menu: NSMenu) {
        for item in menu.items {
            if let target = item.target, target === self {
                item.isEnabled = validateMenuItem(item)
            }

            if let submenu = item.submenu {
                refreshManagedMenuState(in: submenu)
            }
        }
    }


    func activeEditableTextResponder() -> NSTextView? {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        guard let textView = window?.firstResponder as? NSTextView,
              textView.isEditable else { return nil }
        return textView
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let controller = mainWindowController
        let windowID = controller?.windowID
        let activeSession = windowID.flatMap { documentStore.activeSession(in: $0) }
        let hasDocument = activeSession?.isBlank == false
        let activePDFSession = activeSession?.isPDF == true ? activeSession : nil
        let canUseReaderShortcuts = (commandWindowContext != nil || NSApp.keyWindow === controller?.window)
            && ReaderShortcutsController.shouldHandlePlainShortcut(for: controller?.window?.firstResponder)

        switch menuItem.action {
        case #selector(performToolAction(_:)):
            guard let command = menuItem.representedObject as? ShortcutCommand else { return false }
            if command.shortcutSection == .pdfToolbar {
                menuItem.state = appConfiguration.layout.pdfToolbar.isSelected(command) ? .on : .off
                return true
            }
            return command == .openPDFToolsSettings || canPerformContextCommand(command)
        case #selector(checkForUpdates(_:)):
            if let title = appUpdateCoordinator?.menuTitle { menuItem.title = title }
            return true
        case #selector(newBlankTab(_:)):
            return true
        case #selector(newWindow(_:)):
            return true
        case #selector(mergeAllWindows(_:)):
            return mainWindowControllers.count > 1
        case #selector(moveCurrentPDFToNewWindow(_:)):
            return hasDocument
        case #selector(moveCurrentPDFToExistingWindow(_:)):
            guard let destinationWindowIDString = menuItem.representedObject as? String,
                  let destinationWindowID = UUID(uuidString: destinationWindowIDString),
                  let sourceWindowID = windowID else { return false }
            return hasDocument &&
                destinationWindowID != sourceWindowID &&
                documentStore.windowIDs().contains(destinationWindowID)
        case #selector(refreshLibraryIndex(_:)), #selector(showLibraryPalette(_:)):
            return appConfiguration.library.folderURLs.isEmpty == false
        case #selector(openLibrarySettings(_:)), #selector(openShortcutSettings(_:)):
            return true
        case #selector(applyAnnotationCommand(_:)), #selector(addOrEditComment(_:)), #selector(removeHighlightUnderCursorAction(_:)):
            return activePDFSession.flatMap { documentStore.loadedPDFDocument(for: $0.id) }?.canAddAnnotations == true
        case #selector(exitHighlightMode(_:)):
            menuItem.state = controller?.isAnnotationModeEnabled == true ? .on : .off
            return controller?.isAnnotationModeEnabled == true
        case #selector(toggleNightMode(_:)):
            menuItem.state = controller?.isNightModeEnabled == true ? .on : .off
            return hasDocument
        case #selector(toggleReadingFocusModeAction(_:)):
            menuItem.state = controller?.isReadingFocusModeEnabled == true ? .on : .off
            return hasDocument
        case #selector(toggleGlobalHorizontalPanLockAction(_:)):
            menuItem.state = appConfiguration.reader.globalHorizontalPanLock ? .on : .off
            return true
        case #selector(toggleSeamlessPagesAction(_:)):
            menuItem.state = appConfiguration.reader.seamlessPages ? .on : .off
            return true
        case #selector(toggleHorizontalPanLockAction(_:)):
            menuItem.state = !appConfiguration.reader.globalHorizontalPanLock
                && controller?.isHorizontalPanLocked == true ? .on : .off
            return activePDFSession.map { $0.displayMode.usesBookLayout == false } == true
        case #selector(showReadingFocusControlsAction(_:)):
            return hasDocument
        case #selector(saveAnnotations(_:)):
            return activePDFSession?.isDirty == true || controller?.pdfEditor?.draft != nil
        case #selector(editPDF(_:)):
            let command = menuItem.representedObject as? ShortcutCommand
            if command == .editPDF {
                let name = controller?.pdfEditor == nil ? ShortcutCommand.editPDF.menuTitle : L10n.text("Finish Editing", "完成编辑")
                menuItem.title = menuTitle(name, for: .editPDF)
            } else {
                menuItem.state = controller?.pdfEditor?.tool == command?.pdfTool ? .on : .off
            }
            guard controller?.isDemoModeEnabled == false, controller?.window?.attachedSheet == nil,
                  let session = activePDFSession, let document = documentStore.loadedPDFDocument(for: session.id) else { return false }
            return document.canAddAnnotations
        case #selector(mergePDFs(_:)):
            let count = windowID.map { documentStore.selectedPDFSessionIDs(in: $0).count } ?? 0
            let title = count > 1 ? L10n.text("Merge \(count) Selected PDFs…", "合并所选 \(count) 份 PDF…") : ShortcutCommand.mergePDFs.menuTitle
            menuItem.title = menuTitle(title, for: .mergePDFs)
            return (activeSession?.isEPUB != true || count > 1) && controller?.window != nil && controller?.window?.attachedSheet == nil
        case #selector(organizePages(_:)):
            return activePDFSession != nil && controller?.isDemoModeEnabled == false
        case #selector(exportFixedCopy(_:)):
            guard let session = activePDFSession, let doc = documentStore.loadedPDFDocument(for: session.id) else { return false }
            return doc.canFlattenForSharing
        case #selector(exportEditableCopy(_:)), #selector(exportCleanCopy(_:)):
            guard let session = activePDFSession, let doc = documentStore.loadedPDFDocument(for: session.id) else { return false }
            return doc.canCopyContents
        case #selector(shareDocument(_:)):
            return hasDocument
        case #selector(printDocument(_:)):
            guard controller?.window?.attachedSheet == nil,
                  let session = activePDFSession,
                  let document = documentStore.loadedPDFDocument(for: session.id) else { return false }
            return document.isLocked == false && document.allowsPrinting && document.pageCount > 0
        case #selector(exportHighlights(_:)), #selector(copyHighlightsMarkdown(_:)):
            return activePDFSession.map(mayHaveHighlights) == true
        case #selector(exportAllOpenHighlights(_:)):
            guard let windowID else { return false }
            return documentStore.sessions(in: windowID).contains(where: mayHaveHighlights)
        case #selector(undoLastHighlightAction(_:)):
            guard activeEditableTextResponder() == nil else { return false }
            return controller?.hasUndoableHighlight == true
        case #selector(redoLastHighlightAction(_:)):
            guard activeEditableTextResponder() == nil else { return false }
            return controller?.hasRedoableHighlight == true
        case #selector(selectHighlightColor(_:)):
            let palette = documentStore.appConfiguration.annotations.highlights
            let color = palette.colors[menuItem.tag]
            let title = menuTitle("\(menuItem.tag + 1)  \(color.menuTitle)", for: ShortcutCommand.highlightColors[menuItem.tag])
            if menuItem.title != title { menuItem.title = title }
            menuItem.state = menuItem.tag == palette.selectedIndex ? .on : .off
            return true
        case #selector(findInCurrentDocument(_:)), #selector(findInAllOpenDocuments(_:)):
            return hasDocument
        case #selector(showRecentFilesPalette(_:)):
            return documentStore.recentDocumentURLs.isEmpty == false
        case #selector(showAllTabs(_:)):
            return windowID.map { documentStore.recentDocumentEntries(in: $0).isEmpty == false } == true
        case #selector(translateSelection(_:)):
            return canUseReaderShortcuts && controller?.selectedReaderText != nil
        case #selector(copyAsLaTeX(_:)):
            return canUseReaderShortcuts && controller?.canCopyAsLaTeX == true
        case #selector(showQuickOutline(_:)), #selector(splitCurrentPDFRight(_:)), #selector(splitCurrentPDFDown(_:)):
            return canUseReaderShortcuts && hasDocument
        case #selector(focusPaneLeft(_:)), #selector(focusPaneDown(_:)),
             #selector(focusPaneUp(_:)), #selector(focusPaneRight(_:)),
             #selector(swapPaneLeft(_:)), #selector(swapPaneDown(_:)),
             #selector(swapPaneUp(_:)), #selector(swapPaneRight(_:)):
            return canUseReaderShortcuts && controller?.isReaderSplitEnabled == true
        case #selector(togglePaneZoom(_:)):
            menuItem.state = windowID.flatMap { documentStore.zoomedPane(in: $0) } != nil ? .on : .off
            return controller?.isReaderSplitEnabled == true
        case #selector(toggleContinuousReading(_:)):
            if let windowID {
                menuItem.state = documentStore.isContinuousReadingEnabled(in: windowID) ? .on : .off
                return documentStore.isContinuousReadingEnabled(in: windowID)
                    || documentStore.canStartContinuousReadingFromSelection(in: windowID)
            }
            return false
        case #selector(openContainingFolder(_:)), #selector(copyCurrentPDFPath(_:)):
            return hasDocument
        case #selector(copyCurrentPageAsImage(_:)):
            return currentPageImageSession() != nil
        case #selector(sendContextToCodex(_:)):
            menuItem.isHidden = !appConfiguration.integrations.codexEnabled
            let hasSelection = controller?.selectedReaderText != nil
            let dynamicTitle = hasSelection || activeSession?.isEPUB == true
                ? L10n.text("Send Selection to Codex", "发送选中文字到 Codex")
                : L10n.text("Send Page Image to Codex", "发送页面图片到 Codex")
            menuItem.title = menuTitle(dynamicTitle, for: .sendContextToCodex)
            return appConfiguration.integrations.codexEnabled && (hasSelection || activePDFSession != nil)
        case #selector(sendCurrentPDFToCodex(_:)):
            menuItem.isHidden = !appConfiguration.integrations.codexEnabled
            return appConfiguration.integrations.codexEnabled && activePDFSession != nil
        case #selector(findNextMatchAction(_:)), #selector(findPreviousMatchAction(_:)):
            return controller?.isFindBarVisible == true
        case #selector(useSidebarTabs(_:)):
            menuItem.state = windowID.map { documentStore.tabPresentationMode(in: $0) == .verticalSidebar } == true ? .on : .off
            return controller != nil
        case #selector(useTitlebarTabs(_:)):
            menuItem.state = windowID.map { documentStore.tabPresentationMode(in: $0) == .horizontalTitlebar } == true ? .on : .off
            return controller != nil
        case #selector(toggleLeftSidebar(_:)):
            menuItem.state = windowID.map { documentStore.isLeftSidebarVisible(in: $0) } == true ? .on : .off
            return windowID.map { documentStore.tabPresentationMode(in: $0) == .verticalSidebar } == true
        case #selector(toggleRightSidebar(_:)):
            menuItem.state = windowID.map { documentStore.isRightSidebarVisible(in: $0) } == true ? .on : .off
            return controller != nil
        case #selector(closeCurrentTab(_:)):
            if controller?.isReaderSplitEnabled == true {
                menuItem.title = menuTitle(L10n.text("Close Focused Pane", "关闭当前阅读区"), for: .closeCurrentTab)
            } else if let windowID,
               documentStore.selectedSessionIDs(in: windowID).count > 1 {
                menuItem.title = menuTitle(L10n.text("Close Selected Tabs", "关闭选中标签页"), for: .closeCurrentTab)
            } else {
                menuItem.title = menuTitle(L10n.text("Close Current Tab", "关闭当前标签页"), for: .closeCurrentTab)
            }
            return controller != nil
        case #selector(closeCurrentWindow(_:)):
            return NSApp.keyWindow != nil || controller != nil
        case #selector(activatePreviousTab(_:)), #selector(activateNextTab(_:)):
            return windowID.map { documentStore.sessionCount(in: $0) > 1 } == true
        case #selector(fitReaderToWidth(_:)):
            menuItem.state = activePDFSession?.scaleMode == .fitWidth ? .on : .off
            return activePDFSession != nil
        case #selector(fitReaderToHeight(_:)):
            menuItem.state = activePDFSession?.scaleMode == .fitHeight ? .on : .off
            return activePDFSession != nil
        case #selector(toggleDisplayModeContinuity(_:)):
            return activePDFSession != nil
        case #selector(fitReaderToTextWidth(_:)):
            menuItem.state = activePDFSession?.scaleMode == .fitTextWidth ? .on : .off
            return activePDFSession != nil
        case #selector(zoomInReader(_:)), #selector(zoomOutReader(_:)),
             #selector(goToFirstPageAction(_:)), #selector(goToLastPageAction(_:)), #selector(beginPageJump(_:)):
            guard let command = menuItem.representedObject as? ShortcutCommand else { return false }
            let name = activeSession?.isEPUB == true ? command.epubTitle : command.menuTitle
            let title = menuTitle(name, for: command)
            if menuItem.title != title { menuItem.title = title }
            if activePDFSession != nil && command != .zoomIn && command != .zoomOut {
                return (controller?.currentPageCount ?? 0) > 0
            }
            return hasDocument
        case #selector(goToNextPageAction(_:)),
             #selector(goToPreviousPageAction(_:)),
             #selector(scrollHalfPageDownAction(_:)),
             #selector(scrollHalfPageUpAction(_:)):
            return hasDocument
        case #selector(navigateBackAction(_:)):
            return controller?.canGoBack == true
        case #selector(navigateForwardAction(_:)):
            return controller?.canGoForward == true
        case #selector(reopenLastClosed(_:)):
            return windowID.map { documentStore.recentlyClosedURLs(in: $0).isEmpty == false } == true
        case #selector(toggleAllPagesOverview(_:)):
            menuItem.state = controller?.isAllPagesOverviewActive == true ? .on : .off
            return activePDFSession != nil
        case #selector(toggleDemoModeAction(_:)):
            menuItem.state = controller?.isDemoModeEnabled == true ? .on : .off
            return activePDFSession != nil || controller?.isDemoModeEnabled == true
        case #selector(toggleImmersiveModeAction(_:)):
            menuItem.state = controller?.isImmersiveModeEnabled == true ? .on : .off
            return hasDocument
        case #selector(toggleReaderSplitAction(_:)):
            menuItem.state = .off
            return controller?.isReaderSplitEnabled == true
        case #selector(toggleRightSidebarModeAction(_:)):
            return activePDFSession != nil && windowID.map { documentStore.isRightSidebarVisible(in: $0) } == true
        case #selector(useSinglePage(_:)):
            menuItem.state = activePDFSession?.displayMode == .singlePage ? .on : .off
            return activePDFSession != nil
        case #selector(useSinglePageContinuous(_:)):
            menuItem.state = activePDFSession?.displayMode == .singlePageContinuous ? .on : .off
            return activePDFSession != nil
        case #selector(useTwoUp(_:)):
            menuItem.state = activePDFSession?.displayMode == .twoUp ? .on : .off
            return activePDFSession != nil
        case #selector(useTwoUpContinuous(_:)):
            menuItem.state = activePDFSession?.displayMode == .twoUpContinuous ? .on : .off
            return activePDFSession != nil
        case #selector(useBook(_:)):
            menuItem.state = activePDFSession?.displayMode == .book ? .on : .off
            return activePDFSession != nil
        case #selector(useBookContinuous(_:)):
            menuItem.state = activePDFSession?.displayMode == .bookContinuous ? .on : .off
            return activePDFSession != nil
        default:
            return true
        }
    }
}

private extension ShortcutCommand {
    var epubTitle: String {
        switch self {
        case .zoomIn: L10n.text("Increase Font Size", "增大字号")
        case .zoomOut: L10n.text("Decrease Font Size", "减小字号")
        case .goToFirstPage: L10n.text("Go to Beginning of Book", "跳转到书首")
        case .goToLastPage: L10n.text("Go to End of Book", "跳转到书末")
        case .gotoPage: L10n.text("Go to Section…", "跳转到分节…")
        default: menuTitle
        }
    }
}

#if DEBUG
extension AppDelegate {
    func installMenuForTesting(
        documentStore: DocumentStore, controllers: [MainWindowController],
        configStore: AppConfigurationStore? = nil
    ) {
        self.documentStore = documentStore
        self.configStore = configStore
        appConfiguration = documentStore.appConfiguration
        mainWindowControllers = Dictionary(uniqueKeysWithValues: controllers.map { ($0.windowID, $0) })
        installMainMenu()
        observeMenuStateChanges()
    }
}
#endif
