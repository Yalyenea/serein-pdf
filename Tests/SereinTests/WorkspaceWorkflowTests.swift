import AppKit
import PDFKit
import Testing
@testable import Serein

@Suite(.serialized)
@MainActor
struct WorkspaceWorkflowTests {
    @Test(arguments: [NSSize(width: 800, height: 600), NSSize(width: 1480, height: 940)])
    func menuCommandsBuildFourPanesAndPreserveLayoutAcrossWindows(contentSize: NSSize) async throws {
        _ = NSApplication.shared
        let previousPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        defer { NSApp.setActivationPolicy(previousPolicy) }
        let store = makeIsolatedDocumentStore()
        let controller = MainWindowController(documentStore: store)
        let window = try #require(controller.window)
        let previousMenu = NSApp.mainMenu
        defer {
            controller.close()
            NSApp.mainMenu = previousMenu
        }
        let fixturePath = ProcessInfo.processInfo.environment["SEREIN_WORKSPACE_QA_PDF"]
        let url = try fixturePath.map { URL(fileURLWithPath: $0) }
            ?? TestPDFFixtures.makeLabeledPDF(named: "workspace-workflow", pageSizes: Array(repeating: NSSize(width: 612, height: 792), count: 6))
        let source = try store.open(documentAt: url)
        // AppKit can shrink this window to the current screen. Reserve its width
        // for the four readers instead of relying on a large desktop plus sidebars.
        store.setLeftSidebarVisible(false, in: controller.windowID)
        store.setRightSidebarVisible(false, in: controller.windowID)
        window.setContentSize(contentSize)
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        let app = AppDelegate()
        app.installMenuForTesting(documentStore: store, controllers: [controller])
        // Menu validation needs this reader to be key. Pump AppKit after the
        // window exists so the second size also receives the activation event.
        TestActivation.forceFrontmost()
        let deadline = Date(timeIntervalSinceNow: 2)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSApp.keyWindow === window || Date() >= deadline else { return }
                NSApp.stop(nil)
                NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    subtype: 0, data1: 0, data2: 0)!, atStart: false)
            }
        }
        NSApp.run()
        timer.invalidate()
        settle(window)
        try #require(NSApp.keyWindow === window)
        let split = try #require(window.contentViewController as? SplitViewController)
        let readers = split.readerWorkspaceViewController
        try #require(readers.canSplitPane(layout: .sideBySide))
        try #require(readers.canSplitPane(layout: .stacked))

        func chooseCurrent(_ command: ShortcutCommand) throws {
            let layout = store.readerLayout(in: controller.windowID)
            try invoke(command, app: app)
            let field = try #require(findView(identifier: "splitDocumentQuery", in: readers.view) as? NSSearchField)
            #expect(field.currentEditor() === window.firstResponder)
            #expect(store.readerLayout(in: controller.windowID) == layout)
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
            #expect(findView(identifier: "splitDocumentPicker", in: readers.view) == nil)
        }

        try chooseCurrent(.splitCurrentPDFRight)
        settle(window)
        try #require(store.readerPanes(in: controller.windowID).count == 2)
        try #require(store.focusedPane(in: controller.windowID) == .secondary)
        try chooseCurrent(.splitCurrentPDFDown)
        settle(window)
        try #require(store.readerPanes(in: controller.windowID).count == 3)
        try invoke(.focusPaneLeft, app: app)
        try #require(store.focusedPane(in: controller.windowID) == .primary)
        try chooseCurrent(.splitCurrentPDFDown)
        settle(window)
        let panes = store.readerPanes(in: controller.windowID)
        #expect(panes.count == 4)
        #expect(Set(panes.compactMap(\.sessionID)).count == 4)
        #expect(store.sessions(in: controller.windowID).map(\.id) == [source.id])
        for (index, pane) in panes.enumerated() {
            let reader = try #require(readers.readerViewController(for: pane.id))
            reader.goToPage(index)
        }
        settle(window)
        controller.flushPendingReadingPositions()
        let positions = try Dictionary(uniqueKeysWithValues: panes.map { pane in
            let reader = try #require(readers.readerViewController(for: pane.id))
            return (pane.id, try #require(reader.currentPosition))
        })
        let savedLayout = store.readerLayout(in: controller.windowID)
        let focusedPane = store.focusedPane(in: controller.windowID)
        try invoke(.togglePaneZoom, app: app)
        #expect(store.zoomedPane(in: controller.windowID) == focusedPane)
        try invoke(.togglePaneZoom, app: app)
        #expect(store.zoomedPane(in: controller.windowID) == nil)
        #expect(store.readerLayout(in: controller.windowID) == savedLayout)

        let otherWindow = store.createWindow()
        let other = try store.open(documentAt: url, in: otherWindow)
        #expect(other.id != source.id)
        #expect(try store.pdfDocument(for: other.id) === store.pdfDocument(for: source.id))
        store.closeWindow(id: otherWindow)
        settle(window)
        #expect(store.readerLayout(in: controller.windowID) == savedLayout)
        #expect(store.focusedPane(in: controller.windowID) == focusedPane)
        for pane in panes {
            let reader = try #require(readers.readerViewController(for: pane.id))
            let before = try #require(positions[pane.id])
            let after = try #require(reader.currentPosition)
            #expect(after.pageIndex == before.pageIndex)
            #expect(abs(after.point.y - before.point.y) < 2)
            #expect(!reader.pdfView.visiblePages.isEmpty)
            let page = try #require(reader.pdfView.document?.page(at: after.pageIndex))
            let visibleBounds = reader.pdfView.convert(reader.pdfView.bounds, to: page)
            #expect(!visibleBounds.intersection(page.bounds(for: .cropBox)).isEmpty)
        }

        if fixturePath != nil {
            try await capture(window)
        }
        try invoke(.closeCurrentTab, app: app)
        settle(window)
        #expect(store.readerPanes(in: controller.windowID).count == 3)
        #expect(store.sessions(in: controller.windowID).map(\.id) == [source.id])
        #expect(window.firstResponder === split.readerViewController.pdfView)
    }

    @Test
    func windowMoveMenuListsOpenDestinationsAndMovesTheClickedTab() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let sourceID = store.defaultWindowID
        let url = try TestPDFFixtures.makeBlankPDF(named: "window-menu-source", pageCount: 3)
        let destinationURL = try TestPDFFixtures.makeBlankPDF(named: "window-menu-destination", pageCount: 3)
        defer {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: destinationURL.deletingLastPathComponent())
        }
        let document = try store.open(documentAt: url, in: sourceID)
        let position = ReadingPosition(pageIndex: 2, point: CGPoint(x: 16, y: 72))
        store.updateReadingPosition(position, scaleFactor: 1.8, for: document.id)
        let remainingTab = store.newBlankTab(in: sourceID)
        let destinationID = store.createWindow(copyingFrom: sourceID)
        let destinationDocument = try store.open(documentAt: destinationURL, in: destinationID)
        let destinationPosition = ReadingPosition(pageIndex: 1, point: CGPoint(x: 20, y: 60))
        store.updateReadingPosition(destinationPosition, scaleFactor: 1.3, for: destinationDocument.id)
        let emptyID = store.createWindow(copyingFrom: sourceID)
        let closedID = store.createWindow(copyingFrom: sourceID)
        store.closeWindow(id: closedID)
        let selector = TabWindowMoveMenu(owner: NSViewController(), documentStore: store, windowID: sourceID)
        var activatedWindows: [UUID] = []
        selector.onWindowActivationRequested = { activatedWindows.append($0) }
        let menu = try #require(selector.moveWindowMenu(for: document.id))

        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "Window 2: \(destinationDocument.title)", "Window 3: Empty Window", "New window"
        ])
        #expect(menu.items[2].isSeparatorItem)
        let item = try #require(menu.items.first)
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))

        #expect(store.sessions(in: sourceID).map(\.id) == [remainingTab.id])
        #expect(store.sessions(in: destinationID).map(\.id) == [destinationDocument.id, document.id])
        #expect(store.activeSessionID(in: destinationID) == document.id)
        #expect(store.sessions(in: emptyID).isEmpty)
        #expect(activatedWindows == [destinationID])
        #expect(store.session(for: document.id)?.lastReadPosition == position)
        #expect(store.session(for: document.id)?.zoomScale == 1.8)
        #expect(store.session(for: destinationDocument.id)?.lastReadPosition == destinationPosition)
        #expect(store.session(for: destinationDocument.id)?.zoomScale == 1.3)
    }

    private func invoke(_ command: ShortcutCommand, app: AppDelegate) throws {
        let menu = try #require(NSApp.mainMenu)
        let item = try #require(find(command, in: menu))
        #expect(app.validateMenuItem(item))
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }

    private func find(_ command: ShortcutCommand, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.representedObject as? ShortcutCommand == command { return item }
            if let submenu = item.submenu, let match = find(command, in: submenu) { return match }
        }
        return nil
    }

    private func settle(_ window: NSWindow) {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
        window.layoutIfNeeded()
    }

    private func capture(_ window: NSWindow, name: String = "workspace-four-panes") async throws {
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".tmp/\(name).png")
        window.makeKeyAndOrderFront(nil)
        settle(window)
        try await Task.sleep(for: .seconds(1))
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-l", String(window.windowNumber), output.path]
        try capture.run()
        capture.waitUntilExit()
        #expect(capture.terminationStatus == 0)
    }
}
