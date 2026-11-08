import AppKit
import Testing
@testable import Serein

@Suite(.serialized)
@MainActor
struct WorkspaceSelectorTests {
    @Test
    func bothTabPresentationsSwitchWorkspacesAndRefreshTheirNames() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let firstID = try #require(store.activeWorkspaceID(in: windowID))
        let firstTab = store.newBlankTab(in: windowID)
        let secondID = try #require(store.createWorkspace(name: "Research", in: windowID))
        let secondTab = store.newBlankTab(in: windowID)
        let vertical = VerticalTabsViewController(documentStore: store, windowID: windowID)
        let horizontal = TitlebarTabsController(documentStore: store, windowID: windowID)
        vertical.loadViewIfNeeded()
        horizontal.loadViewIfNeeded()
        let verticalSelector = try #require(findView(identifier: "workspaceFooter", in: vertical.view) as? WorkspaceSelectorView)
        let horizontalSelector = try selector(in: horizontal.view)

        #expect(verticalSelector.testingCurrentWorkspaceName == "Research")
        #expect(horizontalSelector.testingCurrentWorkspaceName == "Research")
        let footer = try #require(findView(identifier: "workspaceFooter", in: vertical.view) as? WorkspaceSelectorView)
        let firstButton = try #require(footer.testingWorkspaceButtons.first)
        #expect(NSApp.sendAction(try #require(firstButton.action), to: firstButton.target, from: firstButton))
        #expect(store.activeWorkspaceID(in: windowID) == firstID)
        #expect(store.sessions(in: windowID).map(\.id) == [firstTab.id])
        #expect(horizontalSelector.testingPicker.testingNameButtons.first?.accessibilityValue() as? String == "Current Space")

        try select(index: 1, in: horizontalSelector)
        #expect(store.activeWorkspaceID(in: windowID) == secondID)
        #expect(store.sessions(in: windowID).map(\.id) == [secondTab.id])
        #expect(verticalSelector.testingCurrentWorkspaceName == "Research")
        store.renameWorkspace(secondID, name: "Papers", in: windowID)
        #expect(verticalSelector.testingCurrentWorkspaceName == "Papers")
        #expect(horizontalSelector.testingCurrentWorkspaceName == "Papers")
        #expect(footer.testingWorkspaceButtons.last?.toolTip == "Papers")
    }

    @Test
    func moveMenuUsesOnlyOtherWorkspacesInTheSameWindow() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let sourceID = try #require(store.activeWorkspaceID(in: windowID))
        let url = try TestPDFFixtures.makeBlankPDF(named: "workspace-move", pageCount: 3)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let document = try store.open(documentAt: url, in: windowID)
        let position = ReadingPosition(pageIndex: 2, point: CGPoint(x: 12, y: 48))
        store.updateReadingPosition(position, scaleFactor: 1.7, for: document.id)
        let remainingTab = store.newBlankTab(in: windowID)
        let destinationID = try #require(store.createWorkspace(name: "Research", in: windowID))
        let destinationTab = store.newBlankTab(in: windowID)
        let destinationLayout = store.readerLayout(in: windowID)
        let otherWindowID = store.createWindow(copyingFrom: windowID)
        store.createWorkspace(name: "Other Window", in: otherWindowID)
        store.activateWorkspace(sourceID, in: windowID)
        let selector = WorkspaceSelectorView(documentStore: store, windowID: windowID)
        let menu = try #require(selector.moveMenu(for: document.id))
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Research", "New space"])
        #expect(menu.items[1].isSeparatorItem)
        let item = try #require(menu.items.first)
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
        #expect(store.activeWorkspaceID(in: windowID) == sourceID)
        #expect(store.sessions(in: windowID).map(\.id) == [remainingTab.id])
        #expect(store.activeSessionID(in: windowID) == remainingTab.id)
        store.activateWorkspace(destinationID, in: windowID)
        #expect(store.sessions(in: windowID).map(\.id) == [destinationTab.id, document.id])
        #expect(store.readerLayout(in: windowID) == destinationLayout)
        #expect(store.session(for: document.id)?.lastReadPosition == position)
        #expect(store.session(for: document.id)?.zoomScale == 1.7)
        #expect(selector.moveMenu(for: destinationTab.id) == nil)
        #expect(selector.moveWindowMenu(for: destinationTab.id) == nil)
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
        let selector = WorkspaceSelectorView(documentStore: store, windowID: sourceID)
        var activatedWindows: [UUID] = []
        selector.onWindowActivationRequested = { activatedWindows.append($0) }
        let menu = try #require(selector.moveWindowMenu(for: document.id))

        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "Window 2: \(destinationDocument.title)", "Window 3: Empty Window", "New window"
        ])
        #expect(menu.items[2].isSeparatorItem)
        try perform(try #require(menu.items.first))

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

    @Test(arguments: [false, true])
    func newDestinationIsAvailableWithoutExistingTargetsAndReceivesClickedTab(newWindow: Bool) throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let sourceID = store.defaultWindowID
        let sourceSpaceID = try #require(store.activeWorkspaceID(in: sourceID))
        let url = try TestPDFFixtures.makeBlankPDF(named: "new-move-destination", pageCount: 3)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let document = try store.open(documentAt: url, in: sourceID)
        let position = ReadingPosition(pageIndex: 2, point: CGPoint(x: 18, y: 54))
        store.updateReadingPosition(position, scaleFactor: 1.6, for: document.id)
        let remainingTab = store.newBlankTab(in: sourceID)
        let selector = WorkspaceSelectorView(documentStore: store, windowID: sourceID)
        var activatedWindows: [UUID] = []
        selector.onWindowActivationRequested = { activatedWindows.append($0) }
        let menu = try #require(newWindow ? selector.moveWindowMenu(for: document.id) : selector.moveMenu(for: document.id))
        #expect(menu.items.map(\.title) == [newWindow ? "New window" : "New space"])

        try perform(try #require(menu.items.first))

        if newWindow {
            let destinationID = try #require(store.windowIDs().first { $0 != sourceID })
            #expect(store.windowIDs().count == 2)
            #expect(store.workspaces(in: sourceID).count == 1)
            #expect(store.sessions(in: sourceID).map(\.id) == [remainingTab.id])
            #expect(store.sessions(in: destinationID).map(\.id) == [document.id])
            #expect(activatedWindows == [destinationID])
        } else {
            #expect(store.windowIDs() == [sourceID])
            #expect(store.workspaces(in: sourceID).count == 2)
            #expect(store.activeWorkspaceID(in: sourceID) != sourceSpaceID)
            #expect(store.sessions(in: sourceID).map(\.id) == [document.id])
            #expect(activatedWindows.isEmpty)
            store.activateWorkspace(sourceSpaceID, in: sourceID)
            #expect(store.sessions(in: sourceID).map(\.id) == [remainingTab.id])
        }
        #expect(store.session(for: document.id)?.lastReadPosition == position)
        #expect(store.session(for: document.id)?.zoomScale == 1.6)
    }

    @Test
    func staleMoveMenusDoNotCreateDestinationsAfterTheClickedTabCloses() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let url = try TestPDFFixtures.makeBlankPDF(named: "stale-move-menu")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let document = try store.open(documentAt: url, in: windowID)
        let selector = WorkspaceSelectorView(documentStore: store, windowID: windowID)
        var activatedWindows: [UUID] = []
        selector.onWindowActivationRequested = { activatedWindows.append($0) }
        let spaceMenu = try #require(selector.moveMenu(for: document.id))
        let windowMenu = try #require(selector.moveWindowMenu(for: document.id))
        store.close(sessionID: document.id, from: windowID)
        let spaceIDs = store.workspaces(in: windowID).map(\.id)

        try perform(try #require(spaceMenu.items.last))
        try perform(try #require(windowMenu.items.last))

        #expect(store.windowIDs() == [windowID])
        #expect(store.workspaces(in: windowID).map(\.id) == spaceIDs)
        #expect(store.sessions(in: windowID).isEmpty)
        #expect(activatedWindows.isEmpty)
    }

    @Test
    func emptyWorkspacesKeepSelectorAvailableInBothPresentations() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let vertical = VerticalTabsViewController(documentStore: store, windowID: windowID)
        let horizontal = TitlebarTabsController(documentStore: store, windowID: windowID)
        vertical.loadViewIfNeeded()
        horizontal.loadViewIfNeeded()
        let footer = try #require(findView(identifier: "workspaceFooter", in: vertical.view) as? WorkspaceSelectorView)
        for selector in [footer, try selector(in: horizontal.view)] {
            #expect(!selector.isHiddenOrHasHiddenAncestor)
            #expect(selector.testingPicker.testingNewButton.title.contains("New space"))
            #expect(!selector.testingPicker.testingNameButtons.isEmpty)
        }
        #expect(horizontal.preferredContentSize.width >= 26)
        #expect(!footer.isHiddenOrHasHiddenAncestor)
        #expect(footer.testingWorkspaceButtons.count == 1)
        #expect(!footer.testingAddButton.isHiddenOrHasHiddenAncestor)
    }

    private func selector(in view: NSView) throws -> WorkspaceSelectorView {
        try #require(findView(identifier: "workspaceSelector", in: view) as? WorkspaceSelectorView)
    }

    private func perform(_ item: NSMenuItem) throws {
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
    }

    private func select(index: Int, in selector: WorkspaceSelectorView) throws {
        let item = selector.testingPicker.testingNameButtons[index]
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }
}
