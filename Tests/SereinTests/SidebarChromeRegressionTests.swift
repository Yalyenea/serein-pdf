import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class SidebarChromeRegressionTests: XCTestCase {
    func testOpeningWindowWithExistingDocumentKeepsManualZoomAfterSidebarLayout() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "opening-manual-zoom", pages: ["alpha beta gamma"]
        ))
        store.setScaleMode(.manual, scaleFactor: 1.25, for: session.id)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        controller.showWindow(nil)
        settle(window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        XCTAssertEqual(split.readerViewController.pdfView.scaleFactor, 1.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.session(for: session.id)).zoomScale, 1.25, accuracy: 0.001)
    }

    func testWindowControlsStayAlignedAcrossTabAndPaneFocusChanges() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let id = store.defaultWindowID
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let a = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "controls-a", pageCount: 2))
        let b = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(named: "controls-b", pageCount: 2))
        let controls = try [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
            try XCTUnwrap(window.standardWindowButton($0))
        }
        func frames() -> [NSRect] { controls.map { $0.convert($0.bounds, to: nil) } }
        window.layoutIfNeeded()
        let expected = frames()
        XCTAssertEqual(expected[0].midX, 18, accuracy: 0.5)
        XCTAssertEqual(window.frame.height - expected[0].midY, 18, accuracy: 0.5)
        func check(_ action: () -> Void, line: UInt = #line) {
            action()
            XCTAssertEqual(frames(), expected, line: line)
            window.layoutIfNeeded()
            XCTAssertEqual(frames(), expected, line: line)
        }
        check { store.activateTab(sessionID: a.id, in: id) }
        check { _ = store.splitPane(from: .primary, layout: .sideBySide, sessionID: b.id, in: id) }
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController
        for mode in [TabPresentationMode.verticalSidebar, .horizontalTitlebar] {
            store.setTabPresentationMode(mode, in: id)
            window.layoutIfNeeded()
            for pane in [ReaderPane.primary, .secondary] {
                let reader = try XCTUnwrap(workspace.readerViewController(for: pane))
                check { reader.onFocusRequested?() }
                XCTAssertEqual(store.focusedPane(in: id), pane)
            }
        }
    }

    func testSettingsLayoutFitsAtMinimumSizeAndTracksGlassWithoutEndingEdits() throws {
        var config = AppConfiguration.default
        let controller = SettingsWindowController(configuration: config) { _ in }
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(window.contentMinSize)
        controller.selectPage(.layout)
        controller.showWindow(nil)
        let content = try XCTUnwrap(window.contentView)
        let panel = try XCTUnwrap(findView(identifier: "settingsDetail", in: content))
        let sidebar = try XCTUnwrap(findView(identifier: "settingsSidebar", in: content) as? SidebarMaterialView)
        let field = try XCTUnwrap(findView(identifier: "leftSidebarWidthField", in: content) as? NSTextField)
        let scroll = try XCTUnwrap(field.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let category = try XCTUnwrap(findView(identifier: "settingsNav.layout", in: sidebar) as? SettingsCategoryButton)
        window.layoutIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("243", replacementRange: editor.selectedRange())

        for style in AppConfiguration.PaneStyle.allCases {
            config.layout.paneStyle = style
            for glass in [true, false] {
                config.layout.glassEnabled = glass
                controller.sync(configuration: config)
                window.layoutIfNeeded()
                XCTAssertLessThanOrEqual(document.bounds.height, scroll.contentSize.height + 1)
                let inset: CGFloat = style == .comfortable ? 4 : 0
                let area = content.bounds.divided(atDistance: sidebar.bounds.width, from: .minXEdge).remainder
                XCTAssertEqual(panel.frame, area.insetBy(dx: inset, dy: inset))
                XCTAssertEqual(category.state, .on)
                XCTAssertTrue(field.currentEditor() === editor)
                XCTAssertEqual(editor.string, "243")
                if #available(macOS 26, *) {
                    XCTAssertEqual(sidebar.usesWindowMaterial, glass)
                    let selection = findDescendant(of: NSGlassEffectView.self, in: sidebar)
                    XCTAssertEqual(selection != nil, glass)
                    if let selection {
                        XCTAssertEqual(selection.convert(selection.bounds, to: category).midY,
                                       category.bounds.midY, accuracy: 0.5)
                    }
                }
            }
        }
    }

    func testHiddenRightSidebarNeverShowsItsToolsDuringLeftSidebarTransitions() throws {
        let policy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(policy) }
        var configuration = AppConfiguration.default
        configuration.layout.paneStyle = .comfortable
        configuration.layout.glassEnabled = true
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
        _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "hidden-outline-tools"))
        store.setLeftSidebarVisible(false)
        store.setRightSidebarVisible(false)
        store.setRightSidebarMode(.annotations, in: store.defaultWindowID)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let right = split.rightSidebarViewController.view
        let tools = try XCTUnwrap(findView(identifier: "rightSidebarModes", in: chrome))
        let panel = try XCTUnwrap(findView(identifier: "readingPanel", in: split.view))
        let toggle = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
        let red = try XCTUnwrap(window.standardWindowButton(.closeButton))
        XCTAssertNil(window.toolbar)
        XCTAssertEqual(toggle.convert(toggle.bounds, to: nil).midY, red.convert(red.bounds, to: nil).midY, accuracy: 0.5)
        XCTAssertTrue(tools.isHiddenOrHasHiddenAncestor)
        for leftVisible in [true, false] {
            controller.toggleDocumentSidebar()
            settle(window, duration: 0.07)
            XCTAssertTrue(right.visibleRect.isEmpty)
            XCTAssertTrue(tools.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(waitForChromeLayout(in: window))
            XCTAssertTrue(tools.isHiddenOrHasHiddenAncestor)
            let reader = split.readerViewController.pdfView
            let pdfFrame = reader.convert(reader.bounds, to: nil)
            let panelFrame = panel.convert(panel.bounds, to: nil)
            XCTAssertEqual(store.isLeftSidebarVisible, leftVisible)
            XCTAssertEqual(panelFrame.maxY, split.view.bounds.maxY - 4, accuracy: 1)
            XCTAssertEqual(pdfFrame.maxY, panelFrame.maxY, accuracy: 0.5)
            let root = try XCTUnwrap(window.contentView?.superview)
            let point = NSPoint(x: pdfFrame.midX, y: pdfFrame.maxY - 10)
            XCTAssertTrue(root.hitTest(root.convert(point, from: nil))?.isDescendant(of: reader) == true)
        }
    }

    func testReadingPaneStyleSwitchesWithoutChangingTabPlacement() throws {
        let (store, main) = try makeWindow()
        defer { main.close() }
        let window = try XCTUnwrap(main.window)
        window.setContentSize(NSSize(width: 960, height: 540))
        main.showWindow(nil)
        let settings = SettingsWindowController(configuration: store.appConfiguration, documentStore: store) {
            store.updateAppConfiguration($0)
        }
        defer { settings.close() }
        settings.followReaderWindow(main)
        settings.selectPage(.layout)
        let content = try XCTUnwrap(settings.window?.contentView)
        let menu = try XCTUnwrap(findView(identifier: "paneStylePopUp", in: content) as? NSPopUpButton)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController.view
        let panel = try XCTUnwrap(findView(identifier: "readingPanel", in: workspace))
        let reader = split.readerViewController.pdfView
        let controls = try XCTUnwrap(titlebarChromeView(in: window))
        let tools = try XCTUnwrap(findView(identifier: "rightSidebarModes", in: controls))
        let rightToggle = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: controls))
        for placement in [TabPresentationMode.verticalSidebar, .horizontalTitlebar] {
            store.setTabPresentationMode(placement, in: main.windowID)
            settle(window, duration: 0.3)
            let page = try XCTUnwrap(reader.currentPage)
            let tabs = split.titlebarTabsController.view
            for style in [AppConfiguration.PaneStyle.comfortable, .compact] {
                menu.selectItem(withTitle: style == .comfortable ? "Comfortable" : "Compact")
                XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
                settings.sync(configuration: store.appConfiguration)
                settle(window)
                XCTAssertEqual(store.appConfiguration.layout.paneStyle, style)
                XCTAssertEqual(store.tabPresentationMode(in: main.windowID), placement)
                XCTAssertTrue(reader.currentPage === page)
                let inset: CGFloat = style == .comfortable ? 4 : 0
                let panelFrame = panel.convert(panel.bounds, to: nil)
                let area = workspace.convert(workspace.bounds, to: nil)
                XCTAssertEqual(panelFrame.minX, area.minX + inset, accuracy: 1)
                XCTAssertEqual(panelFrame.maxX, area.maxX - inset, accuracy: 1)
                XCTAssertEqual(panelFrame.minY, area.minY + inset, accuracy: 1)
                let horizontal = placement == .horizontalTitlebar
                let top = horizontal ? area.maxY - 36 : area.maxY - inset
                XCTAssertEqual(panelFrame.maxY, top, accuracy: 1)
                XCTAssertEqual(panel.layer?.cornerRadius, style == .comfortable ? 10 : 0)
                XCTAssertEqual(panel.layer?.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                            .layerMinXMaxYCorner, .layerMaxXMaxYCorner])
                XCTAssertNil(window.toolbar)
                XCTAssertEqual(area.maxY - window.contentLayoutRect.maxY, 32, accuracy: 1)
                let leading = horizontal ? nil : documentSidebarButton(in: window)
                let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
                let red = close.convert(close.bounds, to: nil)
                XCTAssertEqual(red.midX, area.maxY - red.midY, accuracy: 0.5)
                XCTAssertEqual(red.midX, 18, accuracy: 0.5)
                for control in [leading, tools, rightToggle].compactMap({ $0 }) {
                    XCTAssertEqual(control.convert(control.bounds, to: nil).midY, red.midY, accuracy: 0.5)
                }
                if horizontal {
                    XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
                    XCTAssertEqual(window.titlebarSeparatorStyle, .none)
                    let tab = try XCTUnwrap(findDescendant(of: DocumentTabItemView.self, in: tabs))
                    let frame = tab.convert(tab.bounds, to: nil)
                    XCTAssertEqual(frame.height, TabChrome.titlebarHeight, accuracy: 1)
                    XCTAssertEqual(frame.maxY, area.maxY, accuracy: 1)
                    XCTAssertEqual(frame.minY, window.contentLayoutRect.maxY, accuracy: 1)
                    XCTAssertEqual(reader.convert(reader.bounds, to: nil).maxY, frame.minY - 4, accuracy: 1)
                }
                let material = try XCTUnwrap(findDescendant(of: ReaderWindowMaterial.self, in: split.view))
                XCTAssertTrue(material.isHidden)
                guard #available(macOS 26, *) else {
                    XCTAssertNil(findView(identifier: "glassSwitch", in: content))
                    continue
                }
                let toggle = try XCTUnwrap(findView(identifier: "glassSwitch", in: content) as? SettingsSwitch)
                let vertical = split.verticalTabsViewController.view
                let tab = try XCTUnwrap(findDescendant(of: DocumentTabItemView.self, in: horizontal ? tabs : vertical))
                let label = try XCTUnwrap(findDescendant(of: NSTextField.self, in: tab))
                let frames = { [panel, reader, label, tools, rightToggle].map { $0.convert($0.bounds, to: nil) } }
                let original = frames()
                for enabled in [true, false] {
                    XCTAssertTrue(toggle.activate())
                    settings.sync(configuration: store.appConfiguration)
                    settle(window)
                    XCTAssertEqual(store.appConfiguration.layout.glassEnabled, enabled)
                    XCTAssertEqual(store.appConfiguration.layout.paneStyle, style)
                    XCTAssertEqual(store.tabPresentationMode(in: main.windowID), placement)
                    XCTAssertEqual(material.isHidden, !enabled)
                    let glass = findDescendant(of: NSGlassEffectView.self, in: tab)
                    XCTAssertEqual(glass != nil, enabled)
                    let rule = try XCTUnwrap(findView(identifier: "tabSelectionIndicator", in: tab))
                    XCTAssertEqual(rule.isHidden, enabled)
                    if let glass {
                        XCTAssertEqual(glass.frame.midY, tab.bounds.midY - (horizontal ? 2 : 0), accuracy: 0.5)
                        XCTAssertEqual(glass.frame.height, 26, accuracy: 0.5)
                    } else if horizontal {
                        XCTAssertEqual(rule.frame.minY, 0, accuracy: 0.5)
                        XCTAssertEqual(rule.frame.width, tab.bounds.width, accuracy: 0.5)
                    }
                    XCTAssertEqual(frames(), original)
                    XCTAssertTrue(reader.currentPage === page)
                }
            }
        }
    }

    func testOutlineToolsStayInTitlebarAndSelectOneMode() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        store.setTabPresentationMode(.horizontalTitlebar, in: controller.windowID)
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 560, height: 500))
        controller.showWindow(nil)
        settle(window)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let bar = try XCTUnwrap(findView(identifier: "rightSidebarModes", in: chrome))
        let strip = try XCTUnwrap((window.contentViewController as? SplitViewController)?.titlebarTabsController.view)
        XCTAssertFalse(bar.convert(bar.bounds, to: nil).intersects(strip.convert(strip.bounds, to: nil)))
        let buttons = bar.subviews.compactMap { $0 as? SidebarModeButton }
        XCTAssertEqual(buttons.count, RightSidebarMode.allCases.count)
        for button in buttons {
            let frame = button.convert(button.bounds, to: nil)
            let root = try XCTUnwrap(window.contentView?.superview)
            let point = root.convert(NSPoint(x: frame.midX, y: frame.midY), from: nil)
            XCTAssertTrue(root.hitTest(point) === button)
            button.performClick(nil)
            XCTAssertEqual(store.rightSidebarMode(in: controller.windowID).rawValue, button.tag)
            XCTAssertEqual(buttons.filter { $0.state == .on }, [button])
        }
    }

    func testRightSidebarButtonStaysReachableInBothTabPlacements() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let root = try XCTUnwrap(window.contentView?.superview)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let right = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome) as? NSButton)
        let left = try XCTUnwrap(documentSidebarButton(in: window))
        window.setContentSize(NSSize(width: 900, height: 520))
        store.updateSidebarWidths(left: 200, right: 120, in: controller.windowID)
        controller.showWindow(nil)
        for placement in [TabPresentationMode.verticalSidebar, .horizontalTitlebar] {
            controller.chooseTabPresentationMode(placement)
            settle(window, duration: 0.3)
            XCTAssertEqual(left.isHidden, placement == .horizontalTitlebar)
            for visible in [true, false, true] {
                if store.isRightSidebarVisible != visible { right.performClick(nil) }
                XCTAssertTrue(waitForChromeLayout(in: window))
                settle(window)
                XCTAssertEqual(store.isRightSidebarVisible, visible)
                XCTAssertEqual(split.splitViewItems[2].isCollapsed, !visible)
                XCTAssertEqual(store.isLeftSidebarVisible, placement == .verticalSidebar)
                XCTAssertEqual(store.tabPresentationMode, placement)
                let frame = right.convert(right.bounds, to: nil)
                XCTAssertFalse(right.isHiddenOrHasHiddenAncestor)
                XCTAssertEqual(window.frame.width - frame.maxX, 8, accuracy: 2)
                let point = root.convert(NSPoint(x: frame.midX, y: frame.midY), from: nil)
                XCTAssertTrue(root.hitTest(point) === right)
                let modes = try XCTUnwrap(findView(identifier: "rightSidebarModes", in: chrome))
                XCTAssertEqual(modes.isHiddenOrHasHiddenAncestor, !visible)
                if visible {
                    XCTAssertLessThanOrEqual(modes.convert(modes.bounds, to: nil).maxX, frame.minX)
                }
                if placement == .horizontalTitlebar {
                    let tabs = split.titlebarTabsController.view
                    let limit = visible ? modes.convert(modes.bounds, to: nil).minX : frame.minX
                    XCTAssertLessThanOrEqual(tabs.convert(tabs.bounds, to: nil).maxX, limit)
                }
            }
        }
    }

    func testQuickOutlineClosesOnlyTheRightSidebar() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let windowID = controller.windowID
        let tabsWereVisible = store.isLeftSidebarVisible(in: windowID)
        XCTAssertTrue(store.isRightSidebarVisible(in: windowID))

        controller.showQuickOutline()

        XCTAssertFalse(store.isRightSidebarVisible(in: windowID))
        XCTAssertEqual(store.isLeftSidebarVisible(in: windowID), tabsWereVisible)
    }

    func testSidebarModeMenuUsesOutlinePaneVisibility() throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        let previousWindowsMenu = app.windowsMenu
        defer {
            app.mainMenu = previousMenu
            app.windowsMenu = previousWindowsMenu
        }
        let (store, controller) = try makeWindow()
        let delegate = AppDelegate()
        defer {
            NotificationCenter.default.removeObserver(delegate)
            controller.close()
        }
        controller.window?.makeKeyAndOrderFront(nil)
        delegate.installMenuForTesting(documentStore: store, controllers: [controller])
        let menu = try XCTUnwrap(app.mainMenu)
        let item = try XCTUnwrap(findMenuItem(.toggleRightSidebarMode, in: menu))
        let left = try XCTUnwrap(findMenuItem(.toggleLeftSidebar, in: menu))
        let right = try XCTUnwrap(findMenuItem(.toggleRightSidebar, in: menu))
        XCTAssertTrue(delegate.validateMenuItem(left))
        let action = try XCTUnwrap(left.action)
        XCTAssertTrue(app.sendAction(action, to: left.target, from: left))
        XCTAssertFalse(store.isLeftSidebarVisible)
        XCTAssertEqual(store.tabPresentationMode, .verticalSidebar)
        XCTAssertTrue(app.sendAction(action, to: left.target, from: left))
        XCTAssertTrue(store.isLeftSidebarVisible)
        store.setTabPresentationMode(.horizontalTitlebar, in: controller.windowID)
        XCTAssertFalse(delegate.validateMenuItem(left))
        XCTAssertTrue(delegate.validateMenuItem(right))
        XCTAssertTrue(delegate.validateMenuItem(item))

        store.setRightSidebarVisible(false, in: controller.windowID)
        XCTAssertFalse(delegate.validateMenuItem(item))
        store.setLeftSidebarVisible(true, in: controller.windowID)
        XCTAssertFalse(delegate.validateMenuItem(item))
    }

    func testAnnotationPreviewSuppressionUsesTheVisibleAnnotationsPane() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let sessionID = try XCTUnwrap(store.activeSessionID(in: controller.windowID))
        let document = try store.pdfDocument(for: sessionID)
        let page = try XCTUnwrap(document.page(at: 0))
        let annotation = PDFAnnotation(bounds: NSRect(x: 30, y: 100, width: 80, height: 18),
                                       forType: .highlight, withProperties: nil)
        annotation.userName = UUID().uuidString
        annotation.color = HighlightColor.pink.nsColor
        annotation.contents = "Comment"
        page.addAnnotation(annotation)
        store.noteHighlightsAdded([HighlightAnnotationRecord(pageIndex: 0, annotation: annotation)],
                                  for: sessionID)
        store.setRightSidebarMode(.annotations, in: controller.windowID)
        let split = try XCTUnwrap(controller.window?.contentViewController as? SplitViewController)
        let groupID = try XCTUnwrap(store.annotationGroups(for: sessionID).first?.groupID)
        split.rightSidebarViewController.annotationsViewController.reveal(groupID: groupID, focusEditor: false)

        store.setLeftSidebarVisible(false, in: controller.windowID)
        XCTAssertEqual(split.readerViewController.shouldSuppressAnnotationPreview?(groupID), true)

        store.setRightSidebarVisible(false, in: controller.windowID)
        store.setLeftSidebarVisible(true, in: controller.windowID)
        XCTAssertEqual(split.readerViewController.shouldSuppressAnnotationPreview?(groupID), false)
    }

    func testHorizontalTabsRemainAttachedWhenWindowShrinksAndTabsChange() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        for index in 0..<12 {
            let session = store.newBlankTab()
            store.renameSession("Document \(index)", for: session.id)
        }
        store.setTabPresentationMode(.horizontalTitlebar)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        controller.showWindow(nil)
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let tabs = split.titlebarTabsController
        for width in [CGFloat(1100), 560, 800] {
            window.setContentSize(NSSize(width: width, height: 500))
            settle(window)
            XCTAssertTrue(tabs.view.window === window,
                          "Window width \(window.frame.width), strip \(tabs.preferredContentSize.width)")
            XCTAssertLessThan(tabs.preferredContentSize.width, window.frame.width)
            XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
            let reader = split.readerWorkspaceViewController.view
            let readerFrame = reader.convert(reader.bounds, to: nil)
            if width == 1100 {
                XCTAssertGreaterThan(tabs.preferredContentSize.width, readerFrame.width / 2)
            }
            let stripFrame = tabs.view.convert(tabs.view.bounds, to: nil)
            let trafficLightEdge = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
                .map { $0.convert($0.bounds, to: nil).maxX }
                .max() ?? 0
            XCTAssertGreaterThan(stripFrame.minX, trafficLightEdge)
            XCTAssertLessThanOrEqual(stripFrame.maxX, readerFrame.maxX + 0.5)
            XCTAssertLessThanOrEqual(stripFrame.maxX, window.frame.width)
            XCTAssertEqual(tabs.view.layer?.borderWidth ?? 0, 0)
            XCTAssertEqual(tabs.view.frame.width, tabs.preferredContentSize.width, accuracy: 0.5)
            let chrome = try XCTUnwrap(titlebarChromeView(in: window))
            XCTAssertTrue(tabs.view.isDescendant(of: chrome))
            XCTAssertLessThanOrEqual((window.contentView?.bounds.maxY ?? 0) - window.contentLayoutRect.maxY, TabChrome.titlebarHeight + 1)
            let pdfView = split.readerViewController.pdfView
            let pdfFrame = pdfView.convert(pdfView.bounds, to: nil)
            XCTAssertTrue(try XCTUnwrap(documentSidebarButton(in: window)).isHidden)
            let button = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
            XCTAssertLessThanOrEqual(stripFrame.maxX, button.convert(button.bounds, to: nil).minX)
            XCTAssertEqual(pdfFrame.maxY, stripFrame.minY - 4, accuracy: 1)
            XCTAssertLessThan(pdfFrame.maxY, button.convert(button.bounds, to: nil).minY)
        }
        _ = store.newBlankTab()
        settle(window)
        XCTAssertTrue(tabs.view.window === window)
    }

    func testToolbarButtonTogglesDocumentSidebarAndKeepsWindowLayoutStable() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        controller.showWindow(nil)
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        window.setContentSize(NSSize(width: 560, height: 500))
        settle(window)
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let button = try XCTUnwrap(documentSidebarButton(in: window))
        XCTAssertEqual(window.toolbarStyle, .unifiedCompact)
        XCTAssertEqual(button.identifier?.rawValue, "toggleDocumentSidebar")
        XCTAssertEqual(button.frame.size.width, 28, accuracy: 0.5)
        // AppKit constraints measure content alignment, excluding button ornamentation.
        XCTAssertEqual(button.alignmentRect(forFrame: button.frame).height, 28, accuracy: 0.5)
        XCTAssertTrue(button.isDescendant(of: chrome))
        XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        let buttonFrame = button.convert(button.bounds, to: nil)
        let contentHeight = window.contentLayoutRect.height
        let windowID = controller.windowID
        let initiallyVisible = store.isLeftSidebarVisible(in: windowID)

        for expectedVisible in [!initiallyVisible, initiallyVisible] {
            button.performClick(nil)
            settle(window, duration: 0.25)
            XCTAssertEqual(store.isLeftSidebarVisible(in: windowID), expectedVisible)
            XCTAssertEqual(store.tabPresentationMode(in: windowID), .verticalSidebar)
            XCTAssertEqual(button.convert(button.bounds, to: nil).minX, buttonFrame.minX, accuracy: 0.5)
            XCTAssertEqual(button.convert(button.bounds, to: nil).minY, buttonFrame.minY, accuracy: 0.5)
            XCTAssertEqual(window.contentLayoutRect.height, contentHeight, accuracy: 0.5)
            let contentTop = split.splitView.convert(split.splitView.bounds, to: nil).maxY
            XCTAssertEqual(contentTop, window.contentView?.bounds.maxY ?? 0, accuracy: 0.5)
            XCTAssertTrue(split.titlebarTabsController.view.isHidden)
            XCTAssertEqual(split.splitViewItems[0].isCollapsed, !expectedVisible)
            let pdfView = split.readerViewController.pdfView
            let pdfTop = pdfView.convert(pdfView.bounds, to: nil).maxY
            XCTAssertEqual(pdfTop, contentTop, accuracy: 1)
            XCTAssertLessThanOrEqual((window.contentView?.bounds.maxY ?? 0) - window.contentLayoutRect.maxY, TabChrome.titlebarHeight + 1)
            XCTAssertTrue(button.isDescendant(of: chrome))
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        }
    }


    func testHiddenWindowAppliesDocumentSidebarVisibilityImmediately() throws {
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let tabsItem = try XCTUnwrap(split.splitViewItems.first {
            $0.viewController === split.verticalTabsViewController.parent
        })
        XCTAssertFalse(window.isVisible)

        for visible in [false, true] {
            store.setLeftSidebarVisible(visible, in: controller.windowID)
            XCTAssertEqual(tabsItem.isCollapsed, !visible)
        }
    }

    func testVisibleBackgroundReaderAppliesTabPlacementImmediately() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Requires animations to distinguish foreground and background updates")
        let app = NSApplication.shared
        let previousPolicy = activateForKeyWindowTests()
        defer { app.setActivationPolicy(previousPolicy) }
        let settingsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                                      styleMask: [.titled], backing: .buffered, defer: false)
        settingsWindow.isReleasedWhenClosed = false
        defer { settingsWindow.close() }

        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let tabsItem = try XCTUnwrap(split.splitViewItems.first {
            $0.viewController === split.verticalTabsViewController.parent
        })
        let tabOverlay = { window.childWindows?.first { $0.identifier?.rawValue == "tabPresentationTransfer" } }
        let tabsStrip = split.titlebarTabsController.view
        window.makeKeyAndOrderFront(nil)
        settle(window)
        XCTAssertTrue(window.isKeyWindow)
        controller.chooseTabPresentationMode(.horizontalTitlebar)
        let foregroundOverlay = try XCTUnwrap(tabOverlay())

        // Settings can open while the reader is already between placements.
        settingsWindow.makeKeyAndOrderFront(nil)
        XCTAssertTrue(app.keyWindow === settingsWindow)
        XCTAssertTrue(window.isVisible)
        XCTAssertNil(foregroundOverlay.parent)
        XCTAssertEqual(tabsStrip.alphaValue, 1)

        for mode in [TabPresentationMode.verticalSidebar, .horizontalTitlebar, .verticalSidebar] {
            controller.chooseTabPresentationMode(mode)

            XCTAssertEqual(store.tabPresentationMode(in: controller.windowID), mode)
            XCTAssertEqual(tabsItem.isCollapsed, mode == .horizontalTitlebar)
            XCTAssertEqual(tabsStrip.isHidden, mode == .verticalSidebar)
            XCTAssertEqual(tabsStrip.alphaValue, 1)
            XCTAssertFalse(split.isApplyingSidebarLayout)
            XCTAssertNil(tabOverlay())
            XCTAssertTrue(app.keyWindow === settingsWindow)
        }
        settle(window, duration: 0.3)
        XCTAssertEqual(store.tabPresentationMode(in: controller.windowID), .verticalSidebar)
        XCTAssertFalse(tabsItem.isCollapsed)
        XCTAssertTrue(tabsStrip.isHidden)
        XCTAssertNil(tabOverlay())
    }

    func testRepeatedDocumentSidebarClicksSettleAtLatestStateWithoutChangingPreferredWidths() throws {
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let button = try XCTUnwrap(documentSidebarButton(in: window))
        let buttonFrame = button.convert(button.bounds, to: nil)
        let widths = store.sidebarWidths(in: controller.windowID)
        let tabsItem = try XCTUnwrap(split.splitViewItems.first {
            $0.viewController === split.verticalTabsViewController.parent
        })

        button.performClick(nil)
        settle(window, duration: 0.03)
        XCTAssertTrue(controller.testingTabTransferTargetFrames.isEmpty)
        XCTAssertTrue(split.titlebarTabsController.view.isHidden)
        button.performClick(nil)
        for _ in 0..<2 { button.performClick(nil) }
        XCTAssertEqual(store.sidebarWidths(in: controller.windowID).left, widths.left)
        XCTAssertEqual(store.sidebarWidths(in: controller.windowID).right, widths.right)
        settle(window, duration: 0.5)

        XCTAssertFalse(tabsItem.isCollapsed)
        XCTAssertEqual(store.tabPresentationMode(in: controller.windowID), .verticalSidebar)
        XCTAssertEqual(store.sidebarWidths(in: controller.windowID).left, widths.left)
        XCTAssertEqual(store.sidebarWidths(in: controller.windowID).right, widths.right)
        XCTAssertEqual(button.convert(button.bounds, to: nil).minX, buttonFrame.minX, accuracy: 0.5)
        XCTAssertEqual(button.convert(button.bounds, to: nil).minY, buttonFrame.minY, accuracy: 0.5)
        let tabsFrame = split.verticalTabsViewController.view.convert(
            split.verticalTabsViewController.view.bounds, to: split.view
        )
        let readerFrame = split.readerWorkspaceViewController.view.convert(
            split.readerWorkspaceViewController.view.bounds, to: split.view
        )
        XCTAssertLessThanOrEqual(tabsFrame.intersection(readerFrame).width, 1)
    }

    func testInterruptedSidebarExpansionReversesAndReopensAtPreferredWidth() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Requires sidebar animation")
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        window.setContentSize(NSSize(width: 1100, height: 650))
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let sidebar = split.rightSidebarViewController.view
        let originalWidth = sidebar.bounds.width
        let chrome = try XCTUnwrap(titlebarChromeView(in: window))
        let tools = try XCTUnwrap(findView(identifier: "rightSidebarModes", in: chrome))
        let toggle = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome))
        let toolsInset = tools.convert(tools.bounds, to: sidebar).minX
        func checkAlignment(line: UInt = #line) {
            XCTAssertTrue(tools.isDescendant(of: chrome), line: line)
            XCTAssertEqual(tools.convert(tools.bounds, to: sidebar).minX, toolsInset, accuracy: 1, line: line)
            let visible = tools.convert(tools.visibleRect, to: chrome)
            XCTAssertFalse(visible.intersects(toggle.convert(toggle.bounds, to: chrome)), line: line)
        }
        let item = split.splitViewItems[2]
        controller.toggleRightSidebar()
        XCTAssertTrue(waitForChromeLayout(in: window))
        controller.toggleRightSidebar()
        settle(window, duration: 0.13)
        checkAlignment()
        XCTAssertFalse(item.isCollapsed)
        controller.toggleRightSidebar()
        XCTAssertTrue(item.isCollapsed)
        settle(window, duration: 0.05)
        checkAlignment()
        XCTAssertTrue(waitForChromeLayout(in: window))
        controller.toggleRightSidebar()
        settle(window, duration: 0.05)
        XCTAssertEqual(sidebar.bounds.width, originalWidth, accuracy: 1)
        checkAlignment()
        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertEqual(sidebar.bounds.width, originalWidth, accuracy: 1)
        checkAlignment()
        XCTAssertEqual(item.minimumThickness, store.appConfiguration.layout.rightSidebarMinWidth)
    }

    func testReversingExplicitTabPlacementContinuesFromCurrentPosition() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Requires tab animation")
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let (store, controller) = try makeWindow()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let pdfID = "pdf:" + (try XCTUnwrap(store.activeSessionID(in: controller.windowID))).uuidString
        controller.chooseTabPresentationMode(.horizontalTitlebar)
        settle(window, duration: 0.03)
        let oldTarget = try XCTUnwrap(controller.testingTabTransferTargetFrames[pdfID])
        controller.chooseTabPresentationMode(.verticalSidebar)
        let reversedSource = try XCTUnwrap(controller.testingTabTransferSourceFrames[pdfID])
        XCTAssertGreaterThan(hypot(reversedSource.midX - oldTarget.midX, reversedSource.midY - oldTarget.midY), 4)
        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertTrue(store.isLeftSidebarVisible)
    }

    func testToolbarButtonOnlyChangesItsOwnWindow() throws {
        let (store, first) = try makeWindow()
        let secondID = store.createWindow(copyingFrom: first.windowID)
        let second = MainWindowController(documentStore: store, windowID: secondID)
        defer { second.close(); first.close() }
        let firstVisible = store.isLeftSidebarVisible(in: first.windowID)
        let secondVisible = store.isLeftSidebarVisible(in: secondID)
        let button = try XCTUnwrap(documentSidebarButton(in: first.window))

        button.performClick(nil)

        XCTAssertNotEqual(store.isLeftSidebarVisible(in: first.windowID), firstVisible)
        XCTAssertEqual(store.isLeftSidebarVisible(in: secondID), secondVisible)
    }

    func testSettingsTabPlacementFollowsTheReaderAndUpdatesItsSidebar() throws {
        _ = NSApplication.shared
        let configuration = AppConfiguration.default
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(appConfiguration: configuration, persistence: persistence)
        let firstID = store.defaultWindowID
        let secondID = store.createWindow(copyingFrom: firstID)
        _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "settings-tab-placement"), in: firstID)
        let first = MainWindowController(documentStore: store, windowID: firstID)
        let second = MainWindowController(documentStore: store, windowID: secondID)
        var configurationPublications = 0
        let settings = SettingsWindowController(configuration: configuration, documentStore: store) { _ in
            configurationPublications += 1
        }
        defer { settings.close(); first.close(); second.close() }

        settings.selectPage(.layout)
        let settingsContent = try XCTUnwrap(settings.window?.contentView)
        let sidebar = try XCTUnwrap(findView(identifier: "settingsTabs.verticalSidebar", in: settingsContent) as? NSButton)
        let titlebar = try XCTUnwrap(findView(identifier: "settingsTabs.horizontalTitlebar", in: settingsContent) as? NSButton)
        let split = try XCTUnwrap(first.window?.contentViewController as? SplitViewController)
        let sidebarItem = try XCTUnwrap(split.splitViewItems.first {
            $0.viewController === split.verticalTabsViewController.parent
        })
        let sidebarToggle = try XCTUnwrap(documentSidebarButton(in: first.window))

        func assertPlacement(_ mode: TabPresentationMode?, line: UInt = #line) {
            XCTAssertEqual(sidebar.isEnabled, mode != nil, line: line)
            XCTAssertEqual(titlebar.isEnabled, mode != nil, line: line)
            XCTAssertEqual(sidebar.state, mode == .verticalSidebar ? .on : .off, line: line)
            XCTAssertEqual(titlebar.state, mode == .horizontalTitlebar ? .on : .off, line: line)
        }

        assertPlacement(nil)
        settings.followReaderWindow(first)
        assertPlacement(.verticalSidebar)
        let settingsWindow = try XCTUnwrap(settings.window)
        settingsWindow.layoutIfNeeded()
        for card in [sidebar, titlebar] {
            let cell = try XCTUnwrap(card.cell)
            // NSButton.performClick bypasses the radio cell's pointer hit test.
            for point in [NSPoint(x: card.bounds.midX, y: card.bounds.midY),
                          NSPoint(x: card.bounds.maxX - 4, y: 8),
                          NSPoint(x: 18, y: card.bounds.maxY - 16)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: .leftMouseDown, location: card.convert(point, to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: settingsWindow.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                XCTAssertTrue(cell.hitTest(for: event, in: card.bounds, of: card).contains(.trackableArea))
            }
        }
        titlebar.performClick(nil)
        assertPlacement(.horizontalTitlebar)
        XCTAssertTrue(sidebarItem.isCollapsed)
        XCTAssertFalse(split.titlebarTabsController.view.isHidden)
        XCTAssertFalse(store.isLeftSidebarVisible(in: firstID))
        XCTAssertTrue(store.isLeftSidebarVisible(in: secondID))
        XCTAssertEqual(store.tabPresentationMode(in: secondID), .verticalSidebar)
        // Placement is saved with the reader window's workspace state.
        let savedWindows = try XCTUnwrap(persistence.state?.workspaceWindows)
        XCTAssertEqual(savedWindows.first { $0.id == firstID }?.tabPresentationMode, .horizontalTitlebar)
        XCTAssertEqual(savedWindows.first { $0.id == secondID }?.tabPresentationMode, .verticalSidebar)

        XCTAssertTrue(sidebarToggle.isHidden)
        sidebar.performClick(nil)
        XCTAssertFalse(sidebarItem.isCollapsed)
        XCTAssertFalse(sidebarToggle.isHidden)
        XCTAssertTrue(split.titlebarTabsController.view.isHidden)
        assertPlacement(.verticalSidebar)
        sidebarToggle.performClick(nil)
        XCTAssertTrue(sidebarItem.isCollapsed)
        XCTAssertTrue(split.titlebarTabsController.view.isHidden)
        assertPlacement(.verticalSidebar)
        titlebar.performClick(nil)
        assertPlacement(.horizontalTitlebar)
        settings.followReaderWindow(second)
        assertPlacement(.verticalSidebar)
        store.setRightSidebarVisible(false, in: firstID)
        store.setLeftSidebarVisible(false, in: secondID)
        assertPlacement(.verticalSidebar)
        store.closeWindow(id: secondID)
        assertPlacement(nil)
        titlebar.performClick(nil)
        XCTAssertEqual(store.tabPresentationMode(in: secondID), .verticalSidebar)
        settings.followReaderWindow(first)
        assertPlacement(.horizontalTitlebar)
        settings.followReaderWindow(nil)
        assertPlacement(nil)
        XCTAssertEqual(configurationPublications, 0)
    }

    func testAllPDFsTransferToPrecomputedPositionsWithoutTakingFocus() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("Tab transfer is disabled when Reduce Motion is enabled")
        }
        let (store, controller) = try makeWindow()
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        defer { controller.close() }
        for index in 1...2 {
            _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "transfer-pdf-\(index)"))
        }
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let sessionID = try XCTUnwrap(store.activeSessionID(in: controller.windowID))
        let button = try XCTUnwrap(documentSidebarButton(in: window))

        for mode in [TabPresentationMode.horizontalTitlebar, .verticalSidebar] {
            XCTAssertTrue(window.makeFirstResponder(split.readerViewController.pdfView))
            let keyWindow = NSApp.keyWindow
            let responder = window.firstResponder
            controller.chooseTabPresentationMode(mode)
            let overlay = try XCTUnwrap(window.childWindows?.first {
                $0.identifier?.rawValue == "tabPresentationTransfer"
            })
            XCTAssertTrue(overlay.ignoresMouseEvents)
            XCTAssertFalse(overlay.isKeyWindow)
            XCTAssertTrue(NSApp.keyWindow === keyWindow)
            let planned = controller.testingTabTransferTargetFrames
            let pdfIDs = Set(store.sessions(in: controller.windowID).map { "pdf:" + $0.id.uuidString })
            XCTAssertEqual(Set(planned.keys.filter { $0.hasPrefix("pdf:") }), pdfIDs)
            let rendered = Set(overlay.contentView?.subviews.compactMap { $0.identifier?.rawValue } ?? [])
            XCTAssertTrue(pdfIDs.isSubset(of: rendered))
            settle(window, duration: 0.5)

            XCTAssertEqual(store.tabPresentationMode(in: controller.windowID), mode)
            XCTAssertEqual(store.activeSessionID(in: controller.windowID), sessionID)
            XCTAssertTrue(window.firstResponder === responder)
            XCTAssertNil(overlay.parent)
            XCTAssertFalse(overlay.isVisible)
            XCTAssertEqual(split.verticalTabsViewController.view.alphaValue, 1)
            XCTAssertEqual(split.titlebarTabsController.view.alphaValue, 1)
            let selected = mode == .verticalSidebar
                ? split.verticalTabsViewController.tabItemView(for: sessionID)
                : split.titlebarTabsController.tabItemView(for: sessionID)
            XCTAssertEqual(try XCTUnwrap(selected).alphaValue, 1)
            for _ in 0..<2 {
                let actualItems = mode == .verticalSidebar
                    ? split.verticalTabsViewController.presentationItems()
                    : split.titlebarTabsController.presentationItems()
                for (id, target) in planned {
                    let item = try XCTUnwrap(actualItems.first { $0.id == id }?.view)
                    let visible = item.visibleRect.intersection(item.bounds)
                    let frame = overlay.convertFromScreen(window.convertToScreen(item.convert(visible, to: nil)))
                    XCTAssertEqual(frame.minX, target.minX, accuracy: 0.5)
                    XCTAssertEqual(frame.minY, target.minY, accuracy: 0.5)
                    XCTAssertEqual(frame.width, target.width, accuracy: 0.5)
                    XCTAssertEqual(frame.height, target.height, accuracy: 0.5)
                }
                settle(window, duration: 0.06)
            }
        }

        // Divider gestures can finish their native layout before notifying the
        // store. That synchronous entry point must also complete the handoff.
        button.performClick(nil)
        settle(window, duration: 0.5)
        let tabsItem = try XCTUnwrap(split.splitViewItems.first {
            $0.viewController === split.verticalTabsViewController.parent
        })
        tabsItem.isCollapsed = false
        store.setLeftSidebarVisible(true, in: controller.windowID)
        settle(window, duration: 0.4)
        XCTAssertFalse(window.childWindows?.contains {
            $0.identifier?.rawValue == "tabPresentationTransfer"
        } == true)
        XCTAssertEqual(split.verticalTabsViewController.view.alphaValue, 1)
        XCTAssertEqual(split.titlebarTabsController.view.alphaValue, 1)
    }

    func testSelectionNavigationSurvivesPendingChromeReflow() throws {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        configuration.reader.fitWidthOnOpen = false
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
        let session = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
            named: "selection-after-chrome", pages: ["First page", "Second page target"]
        ))
        let document = try store.pdfDocument(for: session.id)
        let selection = try XCTUnwrap(document.findString("target", withOptions: []).first)
        let page = try XCTUnwrap(selection.pages.first)
        let bounds = selection.bounds(for: page)
        let expected = ReadingPosition(pageIndex: document.index(for: page),
                                       point: NSPoint(x: bounds.minX, y: bounds.maxY))
        let reader = ReaderViewController(documentStore: store, windowID: store.defaultWindowID)
        reader.targetSessionID = session.id
        reader.loadViewIfNeeded()
        reader.view.frame = NSRect(x: 0, y: 0, width: 800, height: 650)
        reader.view.layoutSubtreeIfNeeded()
        reader.prepareForChromeSizeChange()
        reader.view.frame.size.width = 650

        reader.go(to: selection, setSelection: false)
        reader.reflowForContainerSizeChange()
        reader.testingFlushReadingPositionWriteback()

        XCTAssertEqual(store.session(for: session.id)?.lastReadPosition, expected)
        XCTAssertEqual(reader.pdfView.currentPage.map { document.index(for: $0) }, expected.pageIndex)
        XCTAssertNil(reader.pdfView.currentSelection)
        XCTAssertTrue(reader.pdfView.bounds.intersects(reader.pdfView.convert(bounds, from: page)))
    }

    private func chromePreviewTransform(_ layer: CALayer) throws -> CATransform3D {
        XCTAssertTrue(CATransform3DIsIdentity(layer.sublayerTransform))
        let animation = try XCTUnwrap(layer.animation(forKey: "chromePreview") as? CABasicAnimation)
        return try XCTUnwrap(animation.fromValue as? NSValue).caTransform3DValue
    }

    func testOpeningRightSidebarInTitlebarModePreparesTheWholeFittedViewport() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Requires sidebar animation")
        let policy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(policy) }
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(
            named: "titlebar-fit", pageCount: 4, pageSize: NSSize(width: 594, height: 774)
        ))
        store.setTabPresentationMode(.horizontalTitlebar)
        store.setRightSidebarVisible(false)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let reader = split.readerViewController
        reader.fitToWidth()
        settle(window)
        let clip = try XCTUnwrap(reader.pdfView.documentView?.superview as? NSClipView)
        let layer = try XCTUnwrap(clip.layer)
        let scroll = try XCTUnwrap(clip.enclosingScrollView)
        let scroller = try XCTUnwrap(scroll.verticalScroller)
        let originalScale = reader.pdfView.scaleFactor
        let originalWidth = clip.frame.width
        let position = store.session(for: session.id)?.lastReadPosition

        controller.toggleRightSidebar()
        settle(window, duration: 0.06)
        XCTAssertTrue(reader.testingIsAnimatingChromeSizeChange)
        let preparedScale = reader.pdfView.scaleFactor
        XCTAssertLessThan(preparedScale, originalScale)
        XCTAssertEqual(scroller.alphaValue, scroll.scrollerStyle == .overlay ? 0 : 1)
        XCTAssertEqual(preparedScale * (try chromePreviewTransform(layer)).m11,
                       originalScale * clip.frame.width / originalWidth, accuracy: 0.002)
        XCTAssertEqual(store.session(for: session.id)?.lastReadPosition, position)
        XCTAssertEqual(try XCTUnwrap(store.session(for: session.id)).zoomScale, originalScale, accuracy: 0.001)

        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertEqual(reader.pdfView.scaleFactor, preparedScale, accuracy: 0.002)
        XCTAssertNil(layer.animation(forKey: "chromePreview"))
        XCTAssertEqual(scroller.alphaValue, scroll.scrollerStyle == .overlay ? 0 : 1)
        XCTAssertEqual(reader.lastObservedPDFClipBounds, clip.bounds)
        XCTAssertTrue(reader.scrollVertically(by: 50))
        XCTAssertEqual(scroller.alphaValue, 1)
        reader.testingFlushReadingPositionWriteback()
        XCTAssertEqual(store.session(for: session.id)?.lastReadPosition, reader.currentPosition)

        controller.toggleRightSidebar()
        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertNil(layer.animation(forKey: "chromePreview"))
        XCTAssertEqual(scroller.alphaValue, scroll.scrollerStyle == .overlay ? 0 : 1)
        XCTAssertTrue(reader.scrollVertically(by: -50))
        XCTAssertEqual(scroller.alphaValue, 1)
    }

    func testNarrowingPreviewKeepsBothPageEdgesInsidePDFKitViewport() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let session = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(
            named: "sidebar-page-edges", pageCount: 4, pageSize: NSSize(width: 594, height: 774)
        ))
        let reader = ReaderViewController(documentStore: store, windowID: store.defaultWindowID)
        reader.targetSessionID = session.id
        reader.loadViewIfNeeded()
        reader.view.frame = NSRect(x: 0, y: 0, width: 800, height: 895)
        reader.view.layoutSubtreeIfNeeded()
        reader.fitToWidth()
        let document = try XCTUnwrap(reader.pdfView.documentView)
        let clip = try XCTUnwrap(document.superview as? NSClipView)

        reader.prepareForChromeSizeChange(animated: true)
        reader.prepareChromePreview(forPaneWidth: 590)
        defer { reader.reflowForContainerSizeChange(completesChromeAnimation: true) }
        for width: CGFloat in [700, 600, 590] {
            reader.view.frame.size.width = width
            reader.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(reader.pdfView.frame.width, width, accuracy: 1)
            XCTAssertGreaterThanOrEqual(document.frame.minX, clip.bounds.minX - 0.5)
            XCTAssertLessThanOrEqual(document.frame.maxX, clip.bounds.maxX + 0.5)
        }
    }

    func testAnimatedChromeResizeDefersFitAndPositionWritebackUntilFinalReflow() throws {
        for mode in [ReaderScaleMode.manual, .fitWidth, .fitHeight, .fitTextWidth] {
            _ = NSApplication.shared
            let store = makeIsolatedDocumentStore()
            let session = try store.open(documentAt: TestPDFFixtures.makeSearchablePDF(
                named: "animated-chrome-\(mode.rawValue)",
                pages: Array(repeating: "Sidebar animation preserves the current reading position.", count: 3)
            ))
            store.setDisplayMode(.singlePageContinuous, for: session.id)
            store.setScaleMode(mode, scaleFactor: 1.25, for: session.id)
            let reader = ReaderViewController(documentStore: store, windowID: store.defaultWindowID)
            reader.targetSessionID = session.id
            reader.loadViewIfNeeded()
            reader.view.frame = NSRect(x: 0, y: 0, width: 800, height: 650)
            reader.view.layoutSubtreeIfNeeded()
            _ = reader.go(to: ReadingPosition(pageIndex: 1, point: NSPoint(x: 0, y: 650)))
            reader.testingFlushReadingPositionWriteback()
            let document = try XCTUnwrap(reader.pdfView.document)
            let page = try XCTUnwrap(document.page(at: 1))
            let anchor = reader.pdfView.convert(
                NSPoint(x: reader.pdfView.bounds.midX, y: reader.pdfView.bounds.midY), to: page
            )
            let position = store.session(for: session.id)?.lastReadPosition
            let scale = reader.pdfView.scaleFactor

            reader.prepareForChromeSizeChange(animated: true)
            reader.view.frame.size.width = 650
            reader.view.layoutSubtreeIfNeeded()
            reader.reflowForContainerSizeChange()
            reader.testingFlushReadingPositionWriteback()
            XCTAssertTrue(reader.testingIsAnimatingChromeSizeChange)
            XCTAssertEqual(store.session(for: session.id)?.lastReadPosition, position)
            XCTAssertEqual(reader.pdfView.scaleFactor, scale, accuracy: 0.001)
            let clip = try XCTUnwrap(reader.pdfView.documentView?.superview as? NSClipView)
            let preview = try chromePreviewTransform(XCTUnwrap(clip.layer))
            XCTAssertEqual(preview.m11, preview.m22, accuracy: 0.001)
            if mode == .fitHeight {
                XCTAssertEqual(preview.m11, 1, accuracy: 0.001)
            } else {
                XCTAssertLessThan(preview.m11, 0.9)
                XCTAssertGreaterThan(preview.m11, 0.7)
            }
            reader.view.frame.size.width = 800
            reader.reflowForContainerSizeChange(completesChromeAnimation: true)
            XCTAssertFalse(reader.testingIsAnimatingChromeSizeChange)
            XCTAssertNil(clip.layer?.animation(forKey: "chromePreview"))

            let restoredAnchor = reader.pdfView.convert(
                NSPoint(x: reader.pdfView.bounds.midX, y: reader.pdfView.bounds.midY), to: page
            )
            XCTAssertEqual(store.session(for: session.id)?.scaleMode, mode)
            XCTAssertEqual(reader.pdfView.scaleFactor, scale, accuracy: 0.001)
            XCTAssertEqual(restoredAnchor.x, anchor.x, accuracy: 2)
            XCTAssertEqual(restoredAnchor.y, anchor.y, accuracy: 2)
        }
    }

    func testSwitchingToSplitGroupDuringSidebarAnimationPreservesBothDocuments() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Requires sidebar animation to exercise the overlapping group transition")
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let original = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(
            named: "chrome-original-space", pageCount: 5
        ))
        let first = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(
            named: "chrome-split-first", pageCount: 5
        ), in: windowID)
        let secondURL = try TestPDFFixtures.makeBlankPDF(named: "chrome-split-second", pageCount: 5)
        let secondPane = try XCTUnwrap(store.splitPane(
            from: .primary, layout: .sideBySide, documentAt: secondURL, in: windowID
        ))
        let secondID = try XCTUnwrap(store.displayedSessionID(for: secondPane, in: windowID))
        for (sessionID, pageIndex, mode) in [
            (first.id, 1, ReaderScaleMode.fitWidth), (secondID, 3, .manual),
        ] {
            store.setDisplayMode(.singlePage, for: sessionID)
            store.setScaleMode(mode, scaleFactor: 1.4, for: sessionID)
            store.updateReadingPosition(
                ReadingPosition(pageIndex: pageIndex, point: NSPoint(x: 0, y: 260)),
                scaleFactor: 1.4, for: sessionID
            )
        }
        let splitLayout = store.readerLayout(in: windowID)
        store.activate(sessionID: original.id, in: windowID)
        let controller = MainWindowController(documentStore: store)
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 1200, height: 700))
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        settle(window)
        let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
        let workspace = split.readerWorkspaceViewController
        let button = try XCTUnwrap(documentSidebarButton(in: window))

        button.performClick(nil)
        XCTAssertTrue(split.isApplyingSidebarLayout)
        XCTAssertTrue(split.titlebarTabsController.view.isHidden)
        controller.flushPendingReadingPositions()
        let originalPosition = store.session(for: original.id)?.lastReadPosition
        store.activate(sessionID: first.id, in: windowID)
        XCTAssertTrue(waitForChromeLayout(in: window))

        XCTAssertEqual(store.readerLayout(in: windowID), splitLayout)
        XCTAssertEqual(workspace.allReaderViewControllers.count, 2)
        for (pane, sessionID, pageIndex, mode) in [
            (ReaderPane.primary, first.id, 1, ReaderScaleMode.fitWidth),
            (secondPane, secondID, 3, .manual),
        ] {
            let reader = try XCTUnwrap(workspace.readerViewController(for: pane))
            let document = try XCTUnwrap(reader.pdfView.document)
            XCTAssertEqual(reader.targetSessionID, sessionID)
            XCTAssertEqual(reader.pdfView.currentPage.map { document.index(for: $0) }, pageIndex)
            XCTAssertEqual(store.session(for: sessionID)?.scaleMode, mode)
            XCTAssertFalse(reader.testingIsAnimatingChromeSizeChange)
            XCTAssertGreaterThan(reader.pdfView.bounds.width, 100)
        }
        let restoredPosition = try XCTUnwrap(store.session(for: original.id)?.lastReadPosition)
        let expectedPosition = try XCTUnwrap(originalPosition)
        XCTAssertEqual(restoredPosition.pageIndex, expectedPosition.pageIndex)
        XCTAssertEqual(restoredPosition.pointX, expectedPosition.pointX, accuracy: 0.001)
        XCTAssertEqual(restoredPosition.pointY, expectedPosition.pointY, accuracy: 0.001)

        // A second complete toggle verifies that the reused and newly created
        // readers still accept geometry changes after the group transition.
        button.performClick(nil)
        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertEqual(store.readerLayout(in: windowID), splitLayout)
        XCTAssertEqual(store.session(for: first.id)?.scaleMode, .fitWidth)
        XCTAssertEqual(store.session(for: secondID)?.scaleMode, .manual)
        XCTAssertTrue(workspace.allReaderViewControllers.allSatisfy {
            !$0.testingIsAnimatingChromeSizeChange
        })
    }

    private func makeWindow() throws -> (DocumentStore, MainWindowController) {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "sidebar-regression"))
        let controller = MainWindowController(documentStore: store)
        controller.window?.layoutIfNeeded()
        return (store, controller)
    }

    private func activateForKeyWindowTests() -> NSApplication.ActivationPolicy {
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        guard !app.isActive else { return previousPolicy }
        app.setActivationPolicy(.accessory)
        TestActivation.forceFrontmost()
        // XCTest does not run AppKit's launch loop, which assigns real key windows.
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
            MainActor.assumeIsolated {
                app.stop(nil)
                app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    subtype: 0, data1: 0, data2: 0)!, atStart: false)
            }
        }
        app.run()
        return previousPolicy
    }

    private func settle(_ window: NSWindow, duration: TimeInterval = 0.05) {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: duration))
        window.layoutIfNeeded()
    }

    private func findMenuItem(_ command: ShortcutCommand, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.representedObject as? ShortcutCommand == command { return item }
            if let submenu = item.submenu, let match = findMenuItem(command, in: submenu) { return match }
        }
        return nil
    }
}
