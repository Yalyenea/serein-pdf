import AppKit
import Testing
@testable import Serein

@Suite(.serialized)
@MainActor
struct ImmersiveTabChromeTests {
    init() { SplitViewController.sidebarAnimationDuration = 0 }

    @Test
    func openingOutlineAfterImmersiveKeepsTitlebarTabsHidden() throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)

        controller.toggleImmersiveMode()
        for _ in 0..<3 {
            store.setRightSidebarVisible(true)
            controller.window?.layoutIfNeeded()
            #expect(controller.isImmersiveModeEnabled == false)
            #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
            #expect(split.titlebarTabsController.view.isHidden)
            store.setRightSidebarVisible(false)
            controller.window?.layoutIfNeeded()
            #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
            #expect(split.titlebarTabsController.view.isHidden)
        }
    }

    @Test
    func closingLastSidebarKeepsHorizontalTabsVisibleWhenOutlineReopens() throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        store.setRightSidebarVisible(false)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(!split.titlebarTabsController.view.isHidden)
        #expect(!controller.isImmersiveModeEnabled)
        controller.toggleImmersiveMode()
        #expect(controller.isImmersiveModeEnabled)
        #expect(split.titlebarTabsController.view.isHidden)
        controller.toggleImmersiveMode()
        #expect(!controller.isImmersiveModeEnabled)
        #expect(!store.isLeftSidebarVisible)
        #expect(store.tabPresentationMode == .horizontalTitlebar)
        #expect(store.isRightSidebarVisible)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(!split.titlebarTabsController.view.isHidden)
    }

    @Test(arguments: [false, true])
    func overviewRestoresExplicitTabChromeVisibility(wasHidden: Bool) throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        store.setRightSidebarVisible(false)
        if wasHidden { controller.toggleImmersiveMode() }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        let reader = split.readerViewController
        reader.setAllPagesOverviewActive(true)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(split.titlebarTabsController.view.isHidden)

        reader.setAllPagesOverviewActive(false)
        #expect(split.titlebarTabsController.view.isHidden == wasHidden)
        #expect(!store.isLeftSidebarVisible)
        #expect(!store.isRightSidebarVisible)
    }

    @Test(arguments: [false, true])
    func explicitTabPresentationRestoresTabsAfterImmersive(outlineVisible: Bool) throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        controller.toggleImmersiveMode()
        store.setRightSidebarVisible(outlineVisible)

        store.setTabPresentationMode(.verticalSidebar)
        #expect(store.isLeftSidebarVisible)
        store.setTabPresentationMode(.horizontalTitlebar)
        controller.window?.layoutIfNeeded()
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        _ = store.newBlankTab()
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
    }

    @Test(arguments: [false, true])
    func choosingCurrentTitlebarPlacementRestoresImmersiveTabs(outlineVisible: Bool) throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        controller.toggleImmersiveMode()
        store.setRightSidebarVisible(outlineVisible)
        #expect(store.tabPresentationMode == .horizontalTitlebar)
        #expect(split.titlebarTabsController.view.isHidden)

        controller.chooseTabPresentationMode(.horizontalTitlebar)

        #expect(!split.titlebarTabsController.view.isHidden)
        #expect(!controller.isImmersiveModeEnabled)
        #expect(!store.isLeftSidebarVisible)
        #expect(store.isRightSidebarVisible == outlineVisible)
    }

    @Test(arguments: [false, true])
    func demoRestoresTitlebarVisibilityWithOutlineOpen(wasHidden: Bool) throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        if wasHidden {
            controller.toggleImmersiveMode()
            store.setRightSidebarVisible(true)
        }
        let split = try #require(controller.window?.contentViewController as? SplitViewController)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(split.titlebarTabsController.view.isHidden == wasHidden)

        controller.toggleDemoMode()
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == true)
        controller.toggleDemoMode()

        #expect(store.isRightSidebarVisible)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(split.titlebarTabsController.view.isHidden == wasHidden)
    }

    @Test
    func demoTemporarilyHidesExplicitHorizontalTabsWithBothSidebarsClosed() throws {
        let (store, controller) = try makeController()
        defer { controller.close() }
        store.setTabPresentationMode(.verticalSidebar)
        store.setRightSidebarVisible(false)
        store.setTabPresentationMode(.horizontalTitlebar)
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)

        controller.toggleDemoMode()
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == true)
        controller.toggleDemoMode()
        #expect(titlebarChromeView(in: controller.window)?.isHiddenOrHasHiddenAncestor == false)
        #expect(store.isLeftSidebarVisible == false)
        #expect(store.isRightSidebarVisible == false)
    }

    private func makeController() throws -> (DocumentStore, MainWindowController) {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let url = try TestPDFFixtures.makeLabeledPDF(named: "immersive-tabs")
        _ = try store.open(documentAt: url)
        store.setTabPresentationMode(.horizontalTitlebar)
        store.setRightSidebarVisible(true)
        let controller = MainWindowController(documentStore: store)
        return (store, controller)
    }
}
