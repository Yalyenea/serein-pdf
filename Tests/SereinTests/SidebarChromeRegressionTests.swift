import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class SidebarChromeRegressionTests: XCTestCase {
    func testQuickOutlineClosesTheOutlinePaneAfterSwapping() throws {
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
            defer { controller.close() }
            let windowID = controller.windowID
            let tabsWereVisible = swapped
                ? store.isRightSidebarVisible(in: windowID)
                : store.isLeftSidebarVisible(in: windowID)
            XCTAssertTrue(store.isOutlinePaneVisible(in: windowID))

            controller.showQuickOutline()

            XCTAssertFalse(store.isOutlinePaneVisible(in: windowID))
            XCTAssertEqual(swapped
                ? store.isRightSidebarVisible(in: windowID)
                : store.isLeftSidebarVisible(in: windowID), tabsWereVisible)
        }
    }

    func testSidebarModeMenuUsesOutlinePaneVisibilityInBothPositions() throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        let previousWindowsMenu = app.windowsMenu
        defer {
            app.mainMenu = previousMenu
            app.windowsMenu = previousWindowsMenu
        }
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
            let delegate = AppDelegate()
            defer {
                NotificationCenter.default.removeObserver(delegate)
                controller.close()
            }
            controller.window?.makeKeyAndOrderFront(nil)
            delegate.installMenuForTesting(documentStore: store, controllers: [controller])
            let item = try XCTUnwrap(findMenuItem(.toggleRightSidebarMode, in: try XCTUnwrap(app.mainMenu)))
            store.setTabPresentationMode(.horizontalTitlebar, in: controller.windowID)
            XCTAssertTrue(delegate.validateMenuItem(item))

            store.setOutlinePaneVisible(false, in: controller.windowID)
            XCTAssertFalse(delegate.validateMenuItem(item))
            if swapped { store.setRightSidebarVisible(true, in: controller.windowID) }
            else { store.setLeftSidebarVisible(true, in: controller.windowID) }
            XCTAssertFalse(delegate.validateMenuItem(item))
        }
    }

    func testAnnotationPreviewSuppressionUsesTheVisibleAnnotationsPane() throws {
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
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

            if swapped { store.setRightSidebarVisible(false, in: controller.windowID) }
            else { store.setLeftSidebarVisible(false, in: controller.windowID) }
            XCTAssertEqual(split.readerViewController.shouldSuppressAnnotationPreview?(groupID), true)

            store.setOutlinePaneVisible(false, in: controller.windowID)
            if swapped { store.setRightSidebarVisible(true, in: controller.windowID) }
            else { store.setLeftSidebarVisible(true, in: controller.windowID) }
            XCTAssertEqual(split.readerViewController.shouldSuppressAnnotationPreview?(groupID), false)
        }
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
            XCTAssertNil(window.toolbar)
            if width == 1100 {
                XCTAssertGreaterThan(tabs.preferredContentSize.width, 760)
            }
            let stripFrame = tabs.view.convert(tabs.view.bounds, to: nil)
            let trafficLightEdge = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
                .map { $0.convert($0.bounds, to: nil).maxX }
                .max() ?? 0
            XCTAssertGreaterThan(stripFrame.minX, trafficLightEdge)
            XCTAssertLessThanOrEqual(stripFrame.maxX, window.frame.width)
            XCTAssertEqual(tabs.view.layer?.borderWidth ?? 0, 0)
            XCTAssertEqual(tabs.view.frame.width, tabs.preferredContentSize.width, accuracy: 0.5)
            let chrome = try XCTUnwrap(titlebarChromeView(in: window))
            XCTAssertTrue(tabs.view.isDescendant(of: chrome))
            XCTAssertLessThanOrEqual((window.contentView?.bounds.maxY ?? 0) - window.contentLayoutRect.maxY, 36)
            let pdfView = split.readerViewController.pdfView
            let pdfFrame = pdfView.convert(pdfView.bounds, to: nil)
            let button = try XCTUnwrap(documentSidebarButton(in: window))
            XCTAssertLessThan(pdfFrame.maxY, stripFrame.minY)
            XCTAssertLessThan(pdfFrame.maxY, button.convert(button.bounds, to: nil).minY)
        }
        _ = store.newBlankTab()
        settle(window)
        XCTAssertTrue(tabs.view.window === window)
    }

    func testToolbarButtonTogglesDocumentSidebarInEitherPositionAndKeepsWindowLayoutStable() throws {
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
            defer { controller.close() }
            controller.showWindow(nil)
            let window = try XCTUnwrap(controller.window)
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            window.setContentSize(NSSize(width: 560, height: 500))
            settle(window)
            let chrome = try XCTUnwrap(titlebarChromeView(in: window))
            let button = try XCTUnwrap(documentSidebarButton(in: window))
            XCTAssertNil(window.toolbar)
            XCTAssertEqual(button.identifier?.rawValue, "toggleDocumentSidebar")
            XCTAssertEqual(button.frame.size.width, 28, accuracy: 0.5)
            // AppKit constraints measure content alignment, excluding button ornamentation.
            XCTAssertEqual(button.alignmentRect(forFrame: button.frame).height, 26, accuracy: 0.5)
            XCTAssertTrue(button.isDescendant(of: chrome))
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            let buttonFrame = button.convert(button.bounds, to: nil)
            let contentHeight = window.contentLayoutRect.height
            let windowID = controller.windowID
            let initiallyVisible = swapped
                ? store.isRightSidebarVisible(in: windowID)
                : store.isLeftSidebarVisible(in: windowID)

            for expectedVisible in [!initiallyVisible, initiallyVisible] {
                button.performClick(nil)
                settle(window, duration: 0.25)
                XCTAssertEqual(swapped
                    ? store.isRightSidebarVisible(in: windowID)
                    : store.isLeftSidebarVisible(in: windowID), expectedVisible)
                XCTAssertEqual(store.tabPresentationMode(in: windowID),
                               expectedVisible ? .verticalSidebar : .horizontalTitlebar)
                XCTAssertEqual(button.convert(button.bounds, to: nil).minX, buttonFrame.minX, accuracy: 0.5)
                XCTAssertEqual(button.convert(button.bounds, to: nil).minY, buttonFrame.minY, accuracy: 0.5)
                XCTAssertEqual(window.contentLayoutRect.height, contentHeight, accuracy: 0.5)
                let contentTop = split.splitView.convert(split.splitView.bounds, to: nil).maxY
                if expectedVisible {
                    XCTAssertEqual(contentTop, window.contentView?.bounds.maxY ?? 0, accuracy: 0.5)
                } else {
                    XCTAssertEqual(contentTop, window.contentLayoutRect.maxY, accuracy: 0.5)
                    let pdfView = split.readerViewController.pdfView
                    let pdfTop = pdfView.convert(pdfView.bounds, to: nil).maxY
                    let tabsView = split.titlebarTabsController.view
                    XCTAssertLessThan(pdfTop, tabsView.convert(tabsView.bounds, to: nil).minY)
                    XCTAssertLessThan(pdfTop, button.convert(button.bounds, to: nil).minY)
                }
                XCTAssertLessThanOrEqual((window.contentView?.bounds.maxY ?? 0) - window.contentLayoutRect.maxY, 36)
                XCTAssertTrue(button.isDescendant(of: chrome))
                XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            }
        }
    }


    func testHiddenWindowAppliesDocumentSidebarVisibilityImmediately() throws {
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            let tabsItem = try XCTUnwrap(split.splitViewItems.first {
                $0.viewController === split.verticalTabsViewController
            })
            XCTAssertFalse(window.isVisible)

            for visible in [false, true] {
                if swapped { store.setRightSidebarVisible(visible, in: controller.windowID) }
                else { store.setLeftSidebarVisible(visible, in: controller.windowID) }
                XCTAssertEqual(tabsItem.isCollapsed, !visible)
            }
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

        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            let split = try XCTUnwrap(window.contentViewController as? SplitViewController)
            let tabsItem = try XCTUnwrap(split.splitViewItems.first {
                $0.viewController === split.verticalTabsViewController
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
    }

    func testRepeatedDocumentSidebarClicksSettleAtLatestStateWithoutChangingPreferredWidths() throws {
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        for swapped in [false, true] {
            let (store, controller) = try makeWindow(swapped: swapped)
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
                $0.viewController === split.verticalTabsViewController
            })

            button.performClick(nil)
            settle(window, duration: 0.03)
            let pdfID = "pdf:" + (try XCTUnwrap(store.sessions(in: controller.windowID).first)).id.uuidString
            let oldTarget = try XCTUnwrap(controller.testingTabTransferTargetFrames[pdfID])
            // These requests arrive before the first collapse completes. The last
            // request must survive rather than being dropped by the layout guard.
            button.performClick(nil)
            let reversedSource = try XCTUnwrap(controller.testingTabTransferSourceFrames[pdfID])
            XCTAssertGreaterThan(hypot(reversedSource.midX - oldTarget.midX, reversedSource.midY - oldTarget.midY), 4)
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
    }

    func testToolbarButtonOnlyChangesItsOwnWindow() throws {
        let (store, first) = try makeWindow(swapped: false)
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
        var configuration = AppConfiguration.default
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
            $0.viewController === split.verticalTabsViewController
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

        sidebarToggle.performClick(nil)
        XCTAssertFalse(sidebarItem.isCollapsed)
        XCTAssertTrue(split.titlebarTabsController.view.isHidden)
        assertPlacement(.verticalSidebar)
        store.setTabPresentationMode(.horizontalTitlebar, in: firstID)
        assertPlacement(.horizontalTitlebar)
        settings.followReaderWindow(second)
        assertPlacement(.verticalSidebar)

        configuration.layout.sidebarsSwapped = true
        store.updateAppConfiguration(configuration)
        settings.sync(configuration: configuration)
        assertPlacement(.verticalSidebar)
        XCTAssertEqual(store.tabPresentationMode(in: firstID), .horizontalTitlebar)
        XCTAssertFalse(store.isRightSidebarVisible(in: firstID))
        XCTAssertTrue(store.isRightSidebarVisible(in: secondID))

        store.setRightSidebarVisible(false, in: secondID)
        assertPlacement(.horizontalTitlebar)
        store.setRightSidebarVisible(true, in: firstID)
        assertPlacement(.horizontalTitlebar)
        store.closeWindow(id: secondID)
        assertPlacement(nil)
        sidebar.performClick(nil)
        XCTAssertEqual(store.tabPresentationMode(in: secondID), .horizontalTitlebar)
        settings.followReaderWindow(first)
        assertPlacement(.verticalSidebar)
        settings.followReaderWindow(nil)
        assertPlacement(nil)
        XCTAssertEqual(configurationPublications, 0)
    }

    func testAllPDFsAndSpaceTransferToPrecomputedPositionsWithoutTakingFocus() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("Tab transfer is disabled when Reduce Motion is enabled")
        }
        let (store, controller) = try makeWindow(swapped: false)
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        defer { controller.close() }
        let spaceID = try XCTUnwrap(store.activeWorkspaceID(in: controller.windowID))
        for index in 1...2 {
            _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "transfer-pdf-\(index)"))
        }
        _ = store.createWorkspace(name: "Other", in: controller.windowID)
        store.activateWorkspace(spaceID, in: controller.windowID)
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
            button.performClick(nil)
            let overlay = try XCTUnwrap(window.childWindows?.first {
                $0.identifier?.rawValue == "tabPresentationTransfer"
            })
            XCTAssertTrue(overlay.ignoresMouseEvents)
            XCTAssertFalse(overlay.isKeyWindow)
            XCTAssertTrue(NSApp.keyWindow === keyWindow)
            let planned = controller.testingTabTransferTargetFrames
            let pdfIDs = Set(store.sessions(in: controller.windowID).map { "pdf:" + $0.id.uuidString })
            XCTAssertEqual(Set(planned.keys.filter { $0.hasPrefix("pdf:") }), pdfIDs)
            XCTAssertNotNil(planned["space:" + spaceID.uuidString])
            let rendered = Set(overlay.contentView?.subviews.compactMap { $0.identifier?.rawValue } ?? [])
            XCTAssertTrue(pdfIDs.isSubset(of: rendered))
            XCTAssertTrue(rendered.contains("space:" + spaceID.uuidString))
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
            $0.viewController === split.verticalTabsViewController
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
            reader.view.frame.size.width = 800
            reader.reflowForContainerSizeChange(completesChromeAnimation: true)
            XCTAssertFalse(reader.testingIsAnimatingChromeSizeChange)

            let restoredAnchor = reader.pdfView.convert(
                NSPoint(x: reader.pdfView.bounds.midX, y: reader.pdfView.bounds.midY), to: page
            )
            XCTAssertEqual(store.session(for: session.id)?.scaleMode, mode)
            XCTAssertEqual(reader.pdfView.scaleFactor, scale, accuracy: 0.001)
            XCTAssertEqual(restoredAnchor.x, anchor.x, accuracy: 2)
            XCTAssertEqual(restoredAnchor.y, anchor.y, accuracy: 2)
        }
    }

    func testSwitchingToSplitSpaceDuringSidebarAnimationPreservesBothDocuments() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Requires sidebar animation to exercise the overlapping Space transition")
        let previousPolicy = activateForKeyWindowTests()
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let original = try store.open(documentAt: TestPDFFixtures.makeBlankPDF(
            named: "chrome-original-space", pageCount: 5
        ))
        let originalSpace = try XCTUnwrap(store.activeWorkspaceID(in: windowID))
        let splitSpace = try XCTUnwrap(store.createWorkspace(name: "Compare", in: windowID))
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
        store.activateWorkspace(originalSpace, in: windowID)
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
        // The sidebar toggle now runs as a tab-presentation transfer: chrome
        // layout settles synchronously while the overlay animates above it,
        // so the reader's resized position is final before the Space switch.
        XCTAssertNotNil(window.childWindows?.first {
            $0.identifier?.rawValue == "tabPresentationTransfer"
        })
        controller.flushPendingReadingPositions()
        let originalPosition = store.session(for: original.id)?.lastReadPosition
        store.activateWorkspace(splitSpace, in: windowID)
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
        // readers still accept geometry changes after the Space transition.
        button.performClick(nil)
        XCTAssertTrue(waitForChromeLayout(in: window))
        XCTAssertEqual(store.readerLayout(in: windowID), splitLayout)
        XCTAssertEqual(store.session(for: first.id)?.scaleMode, .fitWidth)
        XCTAssertEqual(store.session(for: secondID)?.scaleMode, .manual)
        XCTAssertTrue(workspace.allReaderViewControllers.allSatisfy {
            !$0.testingIsAnimatingChromeSizeChange
        })
    }

    private func makeWindow(swapped: Bool) throws -> (DocumentStore, MainWindowController) {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        configuration.layout.sidebarsSwapped = swapped
        let store = makeIsolatedDocumentStore(appConfiguration: configuration)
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
