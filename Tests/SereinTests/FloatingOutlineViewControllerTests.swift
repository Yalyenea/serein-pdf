import AppKit
import PDFKit
import Testing
@testable import Serein

@Suite(.serialized)
@MainActor
struct FloatingOutlineViewControllerTests {
    @Test
    func epubSidebarAndRailFollowAnchorsAndRouteSectionJumpsWithoutPDFLoading() throws {
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let book = DocumentSession(url: URL(fileURLWithPath: "sections.epub"))
        store.sessions = [book]
        store.windowWorkspaces[0] = WindowWorkspace(
            id: id, sessionIDs: [book.id], isRightSidebarVisible: false, primarySessionID: book.id
        )
        let floating = FloatingOutlineViewController(documentStore: store, windowID: id)
        floating.loadViewIfNeeded()
        #expect(!floating.testingIsPresented)
        let destination = EPUBDestination(chapter: 0, fragment: "part2")
        store.sessions[0].outlineTree = [
            OutlineNode(title: "Chapter", destination: .epub(.init(chapter: 0, fragment: nil)), children: [
                OutlineNode(title: "Second part", destination: .epub(destination), children: []),
            ]),
        ]
        store.sessions[0].isOutlineLoaded = true
        book.epub?.anchors = ["part2": 70]
        store.notifyChange(.content, windowIDs: [id])
        #expect(floating.testingIsPresented)
        floating.testingSetHovered(true)
        floating.view.frame = NSRect(x: 0, y: 0, width: 292, height: 420)
        floating.view.layoutSubtreeIfNeeded()
        let outline = floating.testingOutlineViewController
        let reloads = outline.outlineReloadCount
        #expect(floating.testingActiveItemIndex == 0)
        #expect(outline.testingActivePath == [0])
        var request: OutlineNavigationRequest?
        floating.onNavigationRequested = { request = $0 }
        let row = try #require(floatingOutlineRows(in: outline.view).first { $0.path == [0, 0] })
        row.performPrimaryAction()
        #expect(request == OutlineNavigationRequest(sessionID: book.id, destination: .epub(destination)))
        store.updateEPUBPosition(.init(chapter: 0, offset: 70), scaleFactor: 1, for: book.id)
        #expect(floating.testingActiveItemIndex == 1)
        #expect(outline.testingActivePath == [0, 0])
        #expect(outline.outlineReloadCount == reloads)
        #expect(!store.isPDFDocumentLoaded(for: book.id))
    }

    @Test
    func pinningKeepsSelectionFilterAndScrollAcrossBothEdges() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "pin-floating", wrapFirstHeading: true))
        store.updateSidebarWidths(left: 180, right: 180, in: id)
        store.setRightSidebarVisible(false)
        store.setRightSidebarMode(.annotations, in: id)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1_120, height: 480))
        let split = try #require(window.contentViewController as? SplitViewController)
        let floating = split.readerWorkspaceViewController.floatingOutlineViewController
        let sidebar = split.rightSidebarViewController.outlineViewController
        flushFloatingOutlineLayout(window)
        let panel = try #require(floating.view.superview)
        #expect(floating.view.frame.maxX == panel.bounds.maxX - 14)
        store.setNavigatorPosition(.left, in: id)
        flushFloatingOutlineLayout(window)
        #expect(floating.view.frame.minX == 14)
        #expect(floating.toggleQuickNavigation())
        let pin = try #require(floatingOutlineView(identifier: "pinFloatingOutline", in: floating.view) as? NSButton)
        #expect(pin.isHidden)
        floating.testingSetHovered(true)
        flushFloatingOutlineLayout(window)
        #expect(!pin.isHiddenOrHasHiddenAncestor)
        #expect(floating.view.frame.minX == 14)
        let field = try #require(floatingOutlineView(identifier: "outlineFilterField", in: floating.view) as? NSSearchField)
        let toggle = try #require(floatingOutlineView(identifier: "outlineExpansionToggleButton", in: floating.view))
        #expect(toggle.frame.maxX < pin.frame.minX)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("Section", replacementRange: editor.selectedRange())
        let outline = floating.testingOutlineViewController
        _ = outline.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
        let selection = try #require(outline.testingSelectedPath)
        let scroll = try #require(floatingOutlineView(identifier: "outlineScrollView", in: outline.view) as? NSScrollView)
        func anchorY(in outline: OutlineViewController, row: Int) throws -> CGFloat {
            let anchor = try #require(floatingOutlineRows(in: outline.view).first { $0.path == [row] })
            return anchor.frame.minY + 6
        }
        let floatingY = try anchorY(in: outline, row: 3)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: floatingY))
        pin.performClick(nil)
        flushFloatingOutlineLayout(window)
        #expect(store.isOutlineSidebarVisible(in: id))
        #expect(!floating.testingIsPresented)
        #expect(field.currentEditor() == nil)
        #expect(sidebar.testingSelectedPath == selection)
        let fixedField = try #require(floatingOutlineView(identifier: "outlineFilterField", in: sidebar.view) as? NSSearchField)
        #expect(fixedField.stringValue == "Section")
        let fixedScroll = try #require(floatingOutlineView(identifier: "outlineScrollView", in: sidebar.view) as? NSScrollView)
        let fixedY = try anchorY(in: sidebar, row: 3)
        #expect(fixedY > floatingY)
        #expect(fixedScroll.contentView.bounds.minY == fixedY)
        let nextY = try anchorY(in: sidebar, row: 5)
        fixedScroll.contentView.scroll(to: NSPoint(x: 0, y: nextY))
        store.updateSearch(query: "Section", scope: store.searchScope(in: id), in: id)
        flushFloatingOutlineLayout(window)
        store.clearSearch(in: id)
        flushFloatingOutlineLayout(window)
        #expect(store.isOutlineSidebarVisible(in: id))
        #expect(fixedScroll.contentView.bounds.minY == nextY)
        #expect(fixedField.stringValue == "Section")
        store.setRightSidebarVisible(false)
        store.setNavigatorPosition(.right, in: id)
        floating.testingSetHovered(true)
        flushFloatingOutlineLayout(window)
        #expect(floating.view.frame.maxX == panel.bounds.maxX - 14)
        #expect(field.stringValue == "Section")
        #expect(outline.testingSelectedPath == selection)
        #expect(scroll.contentView.bounds.minY == (try anchorY(in: outline, row: 5)))
        #expect(field.currentEditor() == nil)
    }

    @Test
    func pinningKeepsQuickNavigationSelectionWhileReaderResizes() throws {
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "pin-keyboard"))
        store.setRightSidebarVisible(false)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try #require(controller.window)
        let split = try #require(window.contentViewController as? SplitViewController)
        let floating = split.readerWorkspaceViewController.floatingOutlineViewController
        flushFloatingOutlineLayout(window)
        #expect(floating.toggleQuickNavigation())
        window.firstResponder?.doCommand(by: #selector(NSResponder.moveDown(_:)))
        let selection = try #require(floating.testingOutlineViewController.testingSelectedPath)
        floating.testingSetHovered(true)
        let pin = try #require(floatingOutlineView(identifier: "pinFloatingOutline", in: floating.view) as? NSButton)
        pin.performClick(nil)
        flushFloatingOutlineLayout(window)
        #expect(split.rightSidebarViewController.outlineViewController.testingSelectedPath == selection)
        #expect(window.firstResponder === split.readerViewController.pdfView)
    }

    @Test
    func pinningSharesCollapsedSectionsWithSidebar() throws {
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "pin-collapsed"))
        store.setRightSidebarVisible(false)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        let floating = split.readerWorkspaceViewController.floatingOutlineViewController
        let sidebar = split.rightSidebarViewController.outlineViewController
        floating.testingSetHovered(true)
        let toggle = try #require(floatingOutlineView(identifier: "outlineExpansionToggleButton", in: floating.view) as? NSButton)
        toggle.performClick(nil)
        let pin = try #require(floatingOutlineView(identifier: "pinFloatingOutline", in: floating.view) as? NSButton)
        pin.performClick(nil)
        #expect(floatingOutlineRows(in: sidebar.view).count == 2)
        let expand = try #require(floatingOutlineView(identifier: "outlineExpansionToggleButton", in: sidebar.view) as? NSButton)
        expand.performClick(nil)
        store.setRightSidebarVisible(false)
        floating.testingSetHovered(true)
        controller.window?.layoutIfNeeded()
        #expect(floatingOutlineRows(in: floating.view).count == 3)
    }

    @Test(arguments: [
        ReaderDisplayMode.singlePage, .twoUp, .singlePageContinuous,
        .twoUpContinuous, .book, .bookContinuous,
    ])
    func floatingOutlineScrollStaysInOutline(mode: ReaderDisplayMode) throws {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        configuration.reader.scrollSpeed = 3
        configuration.layout.floatingOutlineHeight = 240
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
        let session = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "floating-scroll"))
        store.setDisplayMode(mode, for: session.id)
        store.setHorizontalPanLocked(true, for: session.id)
        store.setRightSidebarVisible(false)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        controller.showWindow(nil)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let split = try #require(window.contentViewController as? SplitViewController)
        let floating = split.readerWorkspaceViewController.floatingOutlineViewController
        let reader = split.readerViewController
        floating.testingSetHovered(true)
        flushFloatingOutlineLayout(window)
        let scroll = try #require(
            floatingOutlineView(identifier: "outlineScrollView", in: floating.view) as? NSScrollView
        )
        let clip = scroll.contentView
        let maximumY = max((try #require(clip.documentView)).frame.height - clip.bounds.height, 0)
        try #require(maximumY > 100)
        let location = clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
        let hitPoint = content.superview?.convert(location, from: nil) ?? location
        let hit = try #require(content.hitTest(hitPoint))
        try #require(hit.isDescendant(of: scroll))
        // The overlay occupies PDF coordinates, so bounds alone cannot route it.
        try #require(reader.pdfView.bounds.contains(reader.pdfView.convert(location, from: nil)))
        let position = try #require(reader.testingCurrentReadingPosition)
        let scale = reader.pdfView.scaleFactor

        for origin in [CGFloat(0), maximumY] {
            clip.scroll(to: NSPoint(x: 0, y: origin))
            scroll.reflectScrolledClipView(clip)
            let startY = clip.bounds.minY
            for (delta, phase, momentum) in [
                (Int32(0), Int64(1), Int64(0)),
                (-60, 2, 0), (-60, 2, 0), (0, 4, 0),
                (-20, 0, 1), (-10, 0, 2), (0, 0, 3),
            ] {
                let event = try FloatingOutlineScrollEvent(
                    deltaY: delta, phase: phase, momentum: momentum, window: window, location: location
                )
                let routed = reader.testingRewriteScrollEventAtPointer(event)
                #expect(routed === event)
                if let routed {
                    // Native scrolling reads the fixture's CG backing event.
                    let cg = try #require(routed.cgEvent)
                    scroll.scrollWheel(with: try #require(NSEvent(cgEvent: cg)))
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.008))
                }
            }
            flushFloatingOutlineLayout(window)
            if origin == 0 { #expect(clip.bounds.minY > startY + 20) }
            #expect(clip.bounds.minY <= maximumY + 0.01)
            let after = try #require(reader.testingCurrentReadingPosition)
            #expect(after.pageIndex == position.pageIndex)
            #expect(abs(after.point.x - position.point.x) < 0.01)
            #expect(abs(after.point.y - position.point.y) < 0.01)
            #expect(abs(reader.pdfView.scaleFactor - scale) < 0.001)
        }

        let horizontal = try FloatingOutlineScrollEvent(
            deltaX: -120, deltaY: 0, phase: 1, window: window, location: location
        )
        #expect(reader.testingRewriteScrollEventAtPointer(horizontal) === horizontal)
        let cg = try #require(horizontal.cgEvent)
        scroll.scrollWheel(with: try #require(NSEvent(cgEvent: cg)))
        #expect(clip.bounds.minX == 0)
        #expect(reader.testingCurrentReadingPosition?.pageIndex == position.pageIndex)
    }

    @Test
    func quickNavigationTogglesWithoutSearchFocusAndHandlesArrowKeys() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "quick-floating"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(documentStore: store, windowID: store.defaultWindowID)
        controller.loadViewIfNeeded()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 420),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        defer { window.close() }
        window.layoutIfNeeded()
        var finished = false
        controller.onQuickNavigationEnded = { finished = true }

        #expect(controller.toggleQuickNavigation())
        controller.testingSetHovered(false)
        #expect(controller.testingIsExpanded)
        let field = try #require(floatingOutlineView(identifier: "outlineFilterField", in: controller.view) as? NSSearchField)
        let outline = controller.testingOutlineViewController
        #expect(field.currentEditor() == nil)
        #expect(window.firstResponder === outline.view)
        let initialPath = outline.testingSelectedPath
        let down = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125
        ))
        window.firstResponder?.keyDown(with: down)
        #expect(outline.testingSelectedPath != initialPath)
        let up = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}", isARepeat: false, keyCode: 126
        ))
        window.firstResponder?.keyDown(with: up)
        #expect(outline.testingSelectedPath == initialPath)
        controller.testingSetHovered(true)
        #expect(controller.toggleQuickNavigation())
        #expect(finished)
        #expect(controller.testingIsExpanded == false)

        #expect(controller.toggleQuickNavigation())
        window.firstResponder?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(controller.testingIsExpanded == false)

        var request: OutlineNavigationRequest?
        controller.onNavigationRequested = { request = $0 }
        #expect(controller.toggleQuickNavigation())
        window.firstResponder?.keyDown(with: down)
        window.firstResponder?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(request?.destination == .pdf(ReadingPosition(pageIndex: 1, point: CGPoint(x: 20, y: 190))))
        #expect(controller.testingIsExpanded == false)
    }

    @Test
    func outlineShortcutClosesSidebarAndRoutesKeysToFloatingOutline() async throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "outline-toggle-routing"))
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        controller.showWindow(nil)
        let window = try #require(controller.window)
        let split = try #require(window.contentViewController as? SplitViewController)
        let floating = split.readerWorkspaceViewController.floatingOutlineViewController
        let shortcuts = ReaderShortcutsController(
            shortcutsProvider: { [.quickOutline: KeyboardShortcut(key: "o", modifiers: [])] },
            handlerProvider: { [.quickOutline: { split.showQuickOutline() }] }
        )
        let toggle = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "o", charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31
        ))
        store.setRightSidebarVisible(true)
        #expect(shortcuts.handleShortcutEvent(for: toggle, in: window))
        #expect(store.isOutlineSidebarVisible(in: store.defaultWindowID) == false)
        flushFloatingOutlineLayout(window)
        #expect(shortcuts.handleShortcutEvent(for: toggle, in: window))
        #expect(floating.testingIsExpanded)
        let outline = floating.testingOutlineViewController
        #expect(window.firstResponder === outline.view)
        let down = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125
        ))
        #expect(shortcuts.handleShortcutEvent(for: down, in: window) == false)
        let initialPath = outline.testingSelectedPath
        window.firstResponder?.keyDown(with: down)
        #expect(outline.testingSelectedPath != initialPath)
        #expect(shortcuts.handleShortcutEvent(for: toggle, in: window))
        #expect(floating.testingIsExpanded == false)

        #expect(shortcuts.handleShortcutEvent(for: toggle, in: window))
        let field = try #require(floatingOutlineView(identifier: "outlineFilterField", in: outline.view) as? NSSearchField)
        #expect(window.makeFirstResponder(field))
        try await Task.sleep(for: .milliseconds(20))
        #expect(floating.testingIsExpanded)
        #expect(field.currentEditor() != nil)
        outline.finishQuickNavigation()
        #expect(shortcuts.handleShortcutEvent(for: toggle, in: window))
        floating.testingSetHovered(false)
        split.readerWorkspaceViewController.focusActiveReader()
        try await Task.sleep(for: .milliseconds(20))
        #expect(floating.testingIsExpanded == false)
    }

    @Test
    func railAndExpandedOutlineSharePreciseViewportLocationWithoutRebuilding() throws {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: makeFloatingOutlinePDF(named: "precise-rail"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(documentStore: store, windowID: store.defaultWindowID)
        controller.loadViewIfNeeded()
        let pdfView = PDFView()
        controller.bind(to: pdfView)
        controller.testingSetHovered(true)
        let outline = controller.testingOutlineViewController
        let flattenCount = controller.outlineFlattenCount
        let reloadCount = outline.outlineReloadCount

        NotificationCenter.default.post(
            name: .readerViewportDidChange,
            object: pdfView,
            userInfo: [
                "sessionID": session.id,
                "position": ReadingPosition(pageIndex: 1, point: CGPoint(x: 0, y: 220)),
            ]
        )
        #expect(controller.testingActiveItemIndex == 0)
        #expect(outline.testingActivePath == [0])
        NotificationCenter.default.post(
            name: .readerViewportDidChange,
            object: pdfView,
            userInfo: [
                "sessionID": session.id,
                "position": ReadingPosition(pageIndex: 1, point: CGPoint(x: 0, y: 180)),
            ]
        )
        #expect(controller.testingActiveItemIndex == 1)
        #expect(outline.testingActivePath == [0, 0])
        #expect(controller.outlineFlattenCount == flattenCount)
        #expect(outline.outlineReloadCount == reloadCount)
    }

    @Test
    func readingPositionChangeDoesNotFlattenOutlineAgain() throws {
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: makeFloatingOutlinePDF(named: "stable-floating-outline"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        let flattenCount = controller.outlineFlattenCount

        store.updateReadingPosition(
            ReadingPosition(pageIndex: 2, point: CGPoint(x: 0, y: 100)),
            scaleFactor: 1,
            for: session.id
        )

        #expect(controller.outlineFlattenCount == flattenCount)
        #expect(controller.testingIsPresented)
    }

    @Test
    func floatingOutlinePanelIsTranslucentAndFollowsTheme() throws {
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        ThemeManager.shared.apply(light: .normal, dark: .rosePineMoon)
        app.appearance = NSAppearance(named: .aqua)
        defer {
            ThemeManager.shared.apply(light: .normal, dark: .rosePineMoon)
            app.appearance = previousAppearance
        }

        let store = makeIsolatedDocumentStore()
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.refreshChromeColors()
        let normalColor = try #require(
            controller.testingPanelBackgroundColor?.usingColorSpace(.sRGB)
        )

        ThemeManager.shared.apply(light: .rosePineDawn, dark: .rosePineMoon)
        controller.refreshChromeColors()
        let dawnColor = try #require(
            controller.testingPanelBackgroundColor?.usingColorSpace(.sRGB)
        )
        var resolvedDawnColor: NSColor?
        controller.view.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolvedDawnColor = NightModeStyle.readerBackdropColor.usingColorSpace(.sRGB)
        }
        let expectedDawnColor = try #require(resolvedDawnColor)

        let panel = try #require(
            floatingOutlineView(identifier: "floatingOutlinePanel", in: controller.view)
        )

        #expect(panel is NSVisualEffectView == false)
        #expect(abs(dawnColor.alphaComponent - 0.96) < 0.001)
        #expect(abs(dawnColor.blueComponent - normalColor.blueComponent) > 0.01)
        #expect(abs(dawnColor.redComponent - expectedDawnColor.redComponent) < 0.001)
        #expect(abs(dawnColor.greenComponent - expectedDawnColor.greenComponent) < 0.001)
        #expect(abs(dawnColor.blueComponent - expectedDawnColor.blueComponent) < 0.001)
    }

    @Test
    func glassSwitchKeepsFloatingOutlineFilterAndEditor() throws {
        guard #available(macOS 26, *) else { return }
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-glass"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(documentStore: store, windowID: store.defaultWindowID)
        controller.loadViewIfNeeded()
        controller.testingSetHovered(true)
        let window = NSWindow(contentViewController: controller)
        defer { window.close() }
        window.setContentSize(controller.preferredSize)
        window.layoutIfNeeded()
        let panel = try #require(floatingOutlineView(identifier: "floatingOutlinePanel", in: controller.view))
        let field = try #require(floatingOutlineView(identifier: "outlineFilterField", in: panel) as? NSSearchField)
        #expect(field.font?.pointSize == 13)
        #expect(field.frame.height == 28)
        #expect(field.backgroundColor == .clear)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("Con", replacementRange: editor.selectedRange())
        let selection = editor.selectedRange()
        var config = store.appConfiguration
        for enabled in [true, false, true] {
            config.layout.glassEnabled = enabled
            store.updateAppConfiguration(config)
            window.appearance = NSAppearance(named: enabled ? .darkAqua : .aqua)
            window.layoutIfNeeded()
            let glass = panel.subviews.compactMap { $0 as? NSGlassEffectView }
            #expect(glass.count == (enabled ? 1 : 0))
            #expect((controller.testingPanelBackgroundColor == nil) == enabled)
            if let background = glass.first {
                #expect(background.frame == controller.view.bounds)
                #expect(background.tintColor != nil)
            }
            #expect(field.currentEditor() === editor)
            #expect(editor.string == "Con")
            #expect(editor.selectedRange() == selection)
            field.effectiveAppearance.performAsCurrentDrawingAppearance {
                #expect(ThemeHexColor(color: editor.insertionPointColor) == ThemeHexColor(color: NightModeStyle.primaryTextColor))
            }
        }
        let glass = try #require(panel.subviews.first { $0 is NSGlassEffectView })
        #expect(window.makeFirstResponder(nil))
        controller.testingSetHovered(false)
        #expect(!controller.testingIsExpanded)
        #expect(glass.isHiddenOrHasHiddenAncestor)
        controller.testingSetHovered(true)
        #expect(!glass.isHiddenOrHasHiddenAncestor)
    }

    @Test
    func floatingOutlineAppearsAsRailAndExpandsOnHover() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-rail"))
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        #expect(controller.testingIsPresented == false)

        store.setRightSidebarVisible(false)

        #expect(controller.testingIsPresented)
        #expect(controller.testingItemCount == 3)
        #expect(controller.testingIsExpanded == false)
        #expect(controller.preferredSize.width == 28)

        controller.testingSetHovered(true)

        #expect(controller.testingIsExpanded)
        #expect(controller.preferredSize.width == 300)
        #expect(controller.testingOutlineViewController.isViewLoaded)

        controller.testingSetHovered(false)
        #expect(controller.testingIsExpanded == false)

        store.setRightSidebarVisible(true)
        #expect(controller.testingIsPresented == false)
    }

    @Test
    func floatingOutlineRemainsExpandedWhileSearchFieldIsEditing() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-search-focus"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.testingSetHovered(true)
        let outlineController = controller.testingOutlineViewController
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: controller.preferredSize),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        defer { window.close() }
        window.layoutIfNeeded()
        let filterField = try #require(
            floatingOutlineView(identifier: "outlineFilterField", in: controller.view) as? NSSearchField
        )

        #expect(filterField.isEditable)
        #expect(filterField.isSelectable)
        #expect(window.makeFirstResponder(filterField))
        let editor = try #require(filterField.currentEditor() as? NSTextView)
        editor.insertText("Conclusion", replacementRange: NSRange(location: NSNotFound, length: 0))
        controller.testingSetHovered(false)

        #expect(controller.testingIsExpanded)
        #expect(filterField.stringValue == "Conclusion")
        #expect(floatingOutlineRows(in: outlineController.view).map(\.node.title) == ["Conclusion"])

        #expect(window.makeFirstResponder(nil))

        #expect(controller.testingIsExpanded == false)
    }

    @Test
    func shortFloatingOutlineUsesNaturalHeightAndAvailableSpace() throws {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        configuration.layout.floatingOutlineHeight = 700
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-short-height"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.setMaximumAvailableHeight(700)
        controller.testingSetHovered(true)

        let naturalHeight = controller.preferredSize.height
        #expect(naturalHeight < AppConfiguration.Layout.minimumFloatingOutlineHeight)

        configuration.layout.floatingOutlineHeight = 500
        store.updateAppConfiguration(configuration)
        #expect(controller.preferredSize.height == naturalHeight)

        controller.setMaximumAvailableHeight(naturalHeight - 20)
        #expect(controller.preferredSize.height == naturalHeight - 20)

        controller.setMaximumAvailableHeight(700)
        #expect(controller.preferredSize.height == naturalHeight)
    }

    @Test
    func floatingOutlineHeightTracksVisibleRows() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-visible-rows"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.setMaximumAvailableHeight(700)
        controller.testingSetHovered(true)

        let expandedHeight = controller.preferredSize.height
        let outlineController = controller.testingOutlineViewController
        let toggleButton = try #require(
            floatingOutlineView(
                identifier: "outlineExpansionToggleButton",
                in: outlineController.view
            ) as? NSButton
        )

        toggleButton.performClick(nil)
        let collapsedHeight = controller.preferredSize.height
        #expect(collapsedHeight < expandedHeight)

        toggleButton.performClick(nil)
        #expect(controller.preferredSize.height == expandedHeight)
    }

    @Test
    func floatingOutlineUsesConfiguredMaximumHeightUntilWindowOverridesIt() throws {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        configuration.layout.floatingOutlineHeight = 340
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "floating-height"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.setMaximumAvailableHeight(700)
        controller.testingSetHovered(true)

        #expect(controller.preferredSize.height == 340)

        configuration.layout.floatingOutlineHeight = 410
        store.updateAppConfiguration(configuration)
        #expect(controller.preferredSize.height == 410)

        controller.testingResizeFromTop(by: 25)
        #expect(controller.preferredSize.height == 460)

        configuration.layout.floatingOutlineHeight = 300
        store.updateAppConfiguration(configuration)
        #expect(controller.preferredSize.height == 460)

        controller.testingSetHovered(false)
        controller.testingSetHovered(true)
        #expect(controller.preferredSize.height == 460)

        let otherWindowController = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        otherWindowController.loadViewIfNeeded()
        otherWindowController.setMaximumAvailableHeight(700)
        otherWindowController.testingSetHovered(true)
        #expect(otherWindowController.preferredSize.height == 300)
    }

    @Test
    func floatingOutlineResizesFromEitherEdgeWithinLimits() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "floating-edges"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.setMaximumAvailableHeight(500)
        controller.testingSetHovered(true)

        controller.testingResizeFromTop(by: 40)
        #expect(controller.preferredSize.height == 440)

        controller.testingResizeFromBottom(by: -20)
        #expect(controller.preferredSize.height == 480)

        controller.testingResizeFromTop(by: 100)
        #expect(controller.preferredSize.height == 500)

        controller.testingResizeFromBottom(by: 250)
        #expect(controller.preferredSize.height == 180)
    }

    @Test
    func floatingOutlineCanResizePastConfiguredRangeUpToWindowLimit() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "floating-window-limit"))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.setMaximumAvailableHeight(760)
        controller.testingSetHovered(true)

        controller.testingResizeFromTop(by: 300)

        #expect(controller.preferredSize.height == 760)
    }

    @Test
    func floatingOutlineFollowsTheRightSidebarInBothTabPlacements() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-placement"))
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        for mode in [TabPresentationMode.horizontalTitlebar, .verticalSidebar] {
            store.setTabPresentationMode(mode)
            store.setRightSidebarVisible(false)
            #expect(controller.testingIsPresented)
            store.setRightSidebarVisible(true)
            #expect(controller.testingIsPresented == false)
        }
    }

    @Test
    func floatingOutlineStaysHiddenForPDFWithoutOutline() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "floating-empty"))
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        store.setRightSidebarVisible(false)

        #expect(controller.testingIsPresented == false)
        #expect(controller.testingItemCount == 0)
    }

    @Test
    func floatingOutlineShowsWhenRightSidebarIsNotOnOutlineMode() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-while-annotations"))
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()

        store.setRightSidebarVisible(true)
        store.setRightSidebarMode(.outline, in: store.defaultWindowID)
        #expect(controller.testingIsPresented == false)

        store.setRightSidebarMode(.annotations, in: store.defaultWindowID)
        #expect(controller.testingIsPresented)

        store.setRightSidebarMode(.pages, in: store.defaultWindowID)
        #expect(controller.testingIsPresented)

        store.setRightSidebarMode(.search, in: store.defaultWindowID)
        #expect(controller.testingIsPresented)

        store.setRightSidebarMode(.outline, in: store.defaultWindowID)
        #expect(controller.testingIsPresented == false)
    }

    @Test
    func stackedPaneNumbersStayClearOfTheOutlineRail() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "stacked-rail"))
        store.setRightSidebarVisible(false)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try #require(controller.window)
        let split = try #require(window.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController
        flushFloatingOutlineLayout(window)
        #expect(workspace.splitActivePane(layout: .stacked))
        flushFloatingOutlineLayout(window)
        let rail = workspace.floatingOutlineViewController.view
        let top = try #require(findDescendant(of: PDFContainerView.self, in: workspace.primaryReaderViewController.view))
        let bottom = try #require(findDescendant(of: PDFContainerView.self, in: workspace.activeReaderViewController().view))
        #expect(!rail.isHidden)
        #expect(top.statusBar.frame.maxX < top.convert(rail.bounds, from: rail).minX)
        #expect(bottom.statusBar.frame.maxX == bottom.bounds.maxX - 10)
        #expect(findDescendant(of: PaneNumberLabel.self, in: top.statusBar)?.integerValue == 1)
        #expect(findDescendant(of: PaneNumberLabel.self, in: bottom.statusBar)?.integerValue == 2)
    }

    @Test
    func expandedFloatingOutlineNavigatesWithoutResizingReader() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-navigation"))
        let windowController = MainWindowController(documentStore: store)
        defer { windowController.close() }
        windowController.showWindow(nil)
        store.setRightSidebarVisible(false)
        flushFloatingOutlineLayout(windowController.window)

        let splitController = try #require(
            windowController.window?.contentViewController as? SplitViewController
        )
        let workspace = splitController.readerWorkspaceViewController
        let floatingOutline = workspace.floatingOutlineViewController
        #expect(floatingOutline.testingIsPresented)
        let centerWidthBefore = splitController.splitView.arrangedSubviews[1].frame.width
        let scaleBefore = splitController.readerViewController.pdfView.scaleFactor

        floatingOutline.testingSetHovered(true)
        flushFloatingOutlineLayout(windowController.window)

        #expect(floatingOutline.view.frame.width > 250)
        #expect(abs(splitController.splitView.arrangedSubviews[1].frame.width - centerWidthBefore) < 0.5)
        #expect(abs(splitController.readerViewController.pdfView.scaleFactor - scaleBefore) < 0.001)

        let outlineController = floatingOutline.testingOutlineViewController
        var request: OutlineNavigationRequest?
        floatingOutline.onNavigationRequested = { request = $0 }
        outlineController.view.frame = NSRect(x: 0, y: 0, width: 292, height: 360)
        outlineController.view.layoutSubtreeIfNeeded()
        let rows = floatingOutlineRows(in: outlineController.view)
        #expect(rows.count == 3)

        rows[2].performPrimaryAction()
        #expect(request == OutlineNavigationRequest(
            sessionID: session.id,
            destination: .pdf(ReadingPosition(pageIndex: 2, point: CGPoint(x: 30, y: 170)))
        ))
    }

    @Test
    func floatingOutlineWithUnspecifiedDestinationNavigatesToVisiblePageInLargePDF() throws {
        _ = NSApplication.shared
        let targetPageIndex = 900
        let url = try makeLargeFloatingOutlinePDF(pageCount: 1200, targetPageIndex: targetPageIndex)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let fixture = try #require(PDFDocument(url: url))
        let rawDestination = try #require(fixture.outlineRoot?.child(at: 0)?.destination)
        #expect(rawDestination.point == CGPoint(
            x: kPDFDestinationUnspecifiedValue,
            y: kPDFDestinationUnspecifiedValue
        ))
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: url)
        store.setDisplayMode(.singlePageContinuous, for: session.id)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        controller.showWindow(nil)
        store.setRightSidebarVisible(false)
        flushFloatingOutlineLayout(controller.window)
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController
        let floating = workspace.floatingOutlineViewController
        floating.testingSetHovered(true)
        flushFloatingOutlineLayout(controller.window)
        let row = try #require(floatingOutlineRows(in: floating.testingOutlineViewController.view).first)

        row.performPrimaryAction()
        // Keep the production callback and let PDFKit layout plus trailing writeback settle.
        flushFloatingOutlineLayout(controller.window)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        controller.window?.layoutIfNeeded()
        let reader = workspace.activeReaderViewController()
        let document = try #require(reader.pdfView.document)
        let currentPage = try #require(reader.pdfView.currentPage)
        let visiblePosition = try #require(reader.testingCurrentReadingPosition)

        #expect(visiblePosition.pageIndex == targetPageIndex)
        #expect(document.index(for: currentPage) == targetPageIndex)
        #expect(store.session(for: session.id)?.currentPageIndex == targetPageIndex)
    }

    @Test
    func resizingFloatingOutlineIsSymmetricAndKeepsReaderGeometryStable() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeLongFloatingOutlinePDF(named: "floating-window-resize"))
        let windowController = MainWindowController(documentStore: store)
        defer { windowController.close() }
        windowController.showWindow(nil)
        windowController.window?.setContentSize(NSSize(width: 1_200, height: 900))
        store.setRightSidebarVisible(false)
        flushFloatingOutlineLayout(windowController.window)

        let splitController = try #require(
            windowController.window?.contentViewController as? SplitViewController
        )
        let workspace = splitController.readerWorkspaceViewController
        let floatingOutline = workspace.floatingOutlineViewController
        floatingOutline.testingSetHovered(true)
        flushFloatingOutlineLayout(windowController.window)

        let centerWidthBefore = splitController.splitView.arrangedSubviews[1].frame.width
        let scaleBefore = splitController.readerViewController.pdfView.scaleFactor
        let initialFrame = floatingOutline.view.frame

        floatingOutline.testingResizeFromTop(by: 40)
        flushFloatingOutlineLayout(windowController.window)
        let topResizedFrame = floatingOutline.view.frame
        #expect(abs(topResizedFrame.midY - initialFrame.midY) < 0.5)
        #expect(abs(topResizedFrame.minY - initialFrame.minY + 40) < 0.5)
        #expect(abs(topResizedFrame.maxY - initialFrame.maxY - 40) < 0.5)
        #expect(abs(topResizedFrame.height - initialFrame.height - 80) < 0.5)

        floatingOutline.testingResizeFromBottom(by: -30)
        flushFloatingOutlineLayout(windowController.window)
        let bottomResizedFrame = floatingOutline.view.frame
        #expect(abs(bottomResizedFrame.midY - topResizedFrame.midY) < 0.5)
        #expect(abs(bottomResizedFrame.minY - topResizedFrame.minY + 30) < 0.5)
        #expect(abs(bottomResizedFrame.maxY - topResizedFrame.maxY - 30) < 0.5)
        #expect(abs(bottomResizedFrame.height - topResizedFrame.height - 60) < 0.5)
        #expect(abs(splitController.splitView.arrangedSubviews[1].frame.width - centerWidthBefore) < 0.5)
        #expect(abs(splitController.readerViewController.pdfView.scaleFactor - scaleBefore) < 0.001)
    }

    @Test
    func allPagesOverviewSuppressesAndRestoresFloatingOutline() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: makeFloatingOutlinePDF(named: "floating-overview"))
        let windowController = MainWindowController(documentStore: store)
        defer { windowController.close() }
        windowController.showWindow(nil)
        store.setRightSidebarVisible(false)
        flushFloatingOutlineLayout(windowController.window)

        let splitController = try #require(
            windowController.window?.contentViewController as? SplitViewController
        )
        let floatingOutline = splitController.readerWorkspaceViewController.floatingOutlineViewController
        let reader = splitController.readerViewController
        #expect(floatingOutline.testingIsPresented)

        reader.setAllPagesOverviewActive(true)
        flushFloatingOutlineLayout(windowController.window)
        #expect(reader.isAllPagesOverviewActive)
        #expect(floatingOutline.testingIsPresented == false)

        reader.setAllPagesOverviewActive(false)
        flushFloatingOutlineLayout(windowController.window)
        #expect(reader.isAllPagesOverviewActive == false)
        #expect(floatingOutline.testingIsPresented)
    }

    @Test
    func continuousReadingFloatingOutlineNavigatesAcrossDocuments() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let sessions = try store.open(
            documentsAt: [
                makeFloatingOutlinePDF(named: "floating-continuous-first"),
                makeFloatingOutlinePDF(named: "floating-continuous-second"),
            ],
            in: store.defaultWindowID
        )
        #expect(store.startContinuousReadingFromSelectedSessions(in: store.defaultWindowID))
        store.setRightSidebarVisible(false)
        let controller = FloatingOutlineViewController(
            documentStore: store,
            windowID: store.defaultWindowID
        )
        controller.loadViewIfNeeded()
        controller.testingSetHovered(true)

        let outlineController = controller.testingOutlineViewController
        var request: OutlineNavigationRequest?
        controller.onNavigationRequested = { request = $0 }
        controller.view.frame = NSRect(x: 0, y: 0, width: 292, height: 420)
        controller.view.layoutSubtreeIfNeeded()
        let rows = floatingOutlineRows(in: outlineController.view)
        try #require(rows.count == 8)

        rows[6].performPrimaryAction()

        #expect(request == OutlineNavigationRequest(
            sessionID: sessions[1].id,
            destination: .pdf(ReadingPosition(pageIndex: 1, point: CGPoint(x: 20, y: 190)))
        ))
    }
}

@MainActor
private func makeLargeFloatingOutlinePDF(pageCount: Int, targetPageIndex: Int) throws -> URL {
    let root = try TestPDFFixtures.makeRootDirectory(prefix: "large-floating-outline")
    let url = root.appendingPathComponent("outlined.pdf")
    var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = try #require(CGContext(url as CFURL, mediaBox: &mediaBox, nil))
    for _ in 0..<pageCount {
        context.beginPDFPage(nil)
        context.endPDFPage()
    }
    // A page-only Core Graphics destination leaves both coordinates unspecified.
    CGPDFContextSetOutline(context, [
        kCGPDFOutlineChildren as String: [[
            kCGPDFOutlineTitle as String: "Later chapter",
            kCGPDFOutlineDestination as String: targetPageIndex + 1,
        ]]
    ] as CFDictionary)
    context.closePDF()
    return url
}

private final class FloatingOutlineScrollEvent: NSEvent, @unchecked Sendable {
    private let source: NSEvent
    private let location: NSPoint
    private let targetWindowNumber: Int
    private weak var targetWindow: NSWindow?

    @MainActor
    init(
        deltaX: Int32 = 0, deltaY: Int32, phase: Int64 = 0, momentum: Int64 = 0,
        window: NSWindow, location: NSPoint
    ) throws {
        let cg = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
            wheel1: deltaY, wheel2: deltaX, wheel3: 0
        ))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        cg.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        cg.flags = []
        source = try #require(NSEvent(cgEvent: cg))
        targetWindow = window
        targetWindowNumber = window.windowNumber
        self.location = location
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var type: NSEvent.EventType { .scrollWheel }
    override var cgEvent: CGEvent? { source.cgEvent }
    override var phase: NSEvent.Phase { source.phase }
    override var momentumPhase: NSEvent.Phase { source.momentumPhase }
    override var scrollingDeltaX: CGFloat { source.scrollingDeltaX }
    override var scrollingDeltaY: CGFloat { source.scrollingDeltaY }
    override var hasPreciseScrollingDeltas: Bool { source.hasPreciseScrollingDeltas }
    override var locationInWindow: NSPoint { location }
    override var window: NSWindow? { targetWindow }
    override var windowNumber: Int { targetWindowNumber }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var timestamp: TimeInterval { source.timestamp }
}

@MainActor
private func makeFloatingOutlinePDF(named name: String) throws -> URL {
    let rootDirectory = try TestPDFFixtures.makeRootDirectory(prefix: "serein-floating-outline")
    let url = rootDirectory.appendingPathComponent("\(name).pdf")
    let document = TestPDFFixtures.makeBlankDocument(pageCount: 3)

    let root = PDFOutline()
    let first = PDFOutline()
    first.label = "Introduction"
    first.destination = PDFDestination(page: document.page(at: 0)!, at: CGPoint(x: 10, y: 210))
    let child = PDFOutline()
    child.label = "Background"
    child.destination = PDFDestination(page: document.page(at: 1)!, at: CGPoint(x: 20, y: 190))
    first.insertChild(child, at: 0)
    let second = PDFOutline()
    second.label = "Conclusion"
    second.destination = PDFDestination(page: document.page(at: 2)!, at: CGPoint(x: 30, y: 170))
    root.insertChild(first, at: 0)
    root.insertChild(second, at: 1)
    document.outlineRoot = root

    guard document.write(to: url) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return url
}

@MainActor
private func makeLongFloatingOutlinePDF(named name: String, wrapFirstHeading: Bool = false) throws -> URL {
    let rootDirectory = try TestPDFFixtures.makeRootDirectory(prefix: "serein-floating-outline")
    let url = rootDirectory.appendingPathComponent("\(name).pdf")
    let document = TestPDFFixtures.makeBlankDocument(pageCount: 3)
    let root = PDFOutline()

    for index in 0..<32 {
        let item = PDFOutline()
        item.label = wrapFirstHeading && index == 0
            ? "Section 1 – A chapter heading wrapping across several lines in the narrower sidebar"
            : "Section \(index + 1)"
        item.destination = PDFDestination(
            page: document.page(at: index % 3)!,
            at: CGPoint(x: 20, y: 200 - index)
        )
        root.insertChild(item, at: index)
    }
    document.outlineRoot = root

    guard document.write(to: url) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return url
}

@MainActor
private func floatingOutlineView(identifier: String, in root: NSView) -> NSView? {
    if root.identifier?.rawValue == identifier {
        return root
    }
    for subview in root.subviews {
        if let match = floatingOutlineView(identifier: identifier, in: subview) {
            return match
        }
    }
    return nil
}

@MainActor
private func floatingOutlineRows(in root: NSView) -> [OutlineRowView] {
    var rows: [OutlineRowView] = []
    if let row = root as? OutlineRowView {
        rows.append(row)
    }
    for subview in root.subviews {
        rows.append(contentsOf: floatingOutlineRows(in: subview))
    }
    return rows.sorted { $0.frame.minY < $1.frame.minY }
}

@MainActor
private func flushFloatingOutlineLayout(_ window: NSWindow?) {
    window?.layoutIfNeeded()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    window?.layoutIfNeeded()
}
