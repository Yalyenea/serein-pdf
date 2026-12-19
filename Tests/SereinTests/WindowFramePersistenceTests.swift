import AppKit
import XCTest
@testable import Serein

@MainActor
final class WindowFramePersistenceTests: XCTestCase {
    func testWindowFrameRoundTripsAndPriorWorkspaceJSONDecodesWithoutIt() throws {
        var workspace = WindowWorkspace()
        workspace.windowFrame = WindowFrame(x: 140, y: 90, width: 1080, height: 720)
        let encoded = try JSONEncoder().encode(workspace)
        XCTAssertEqual(try JSONDecoder().decode(WindowWorkspace.self, from: encoded), workspace)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "windowFrame")
        let priorFormat = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(WindowWorkspace.self, from: priorFormat)
        XCTAssertNil(decoded.windowFrame)
        XCTAssertEqual(decoded.id, workspace.id)
    }

    func testDocumentStorePersistsAndRestoresWindowFramesAcrossWindows() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(persistence: persistence)
        let firstWindowID = store.defaultWindowID
        let firstFrame = WindowFrame(x: 120, y: 110, width: 980, height: 680)
        store.updateWindowFrame(firstFrame, in: firstWindowID)

        let secondWindowID = store.createWindow(copyingFrom: firstWindowID)
        XCTAssertEqual(store.windowFrame(in: secondWindowID), firstFrame.cascaded())

        let secondFrame = WindowFrame(x: 340, y: 160, width: 1120, height: 740)
        store.updateWindowFrame(secondFrame, in: secondWindowID)

        // Invalid frames must not overwrite saved frames.
        store.updateWindowFrame(WindowFrame(x: 0, y: 0, width: 0, height: 500), in: firstWindowID)
        store.updateWindowFrame(WindowFrame(x: .nan, y: 10, width: 900, height: 600), in: secondWindowID)

        let restored = makeIsolatedDocumentStore(persistence: persistence)
        try restored.restorePersistedState()

        XCTAssertEqual(restored.windowFrame(in: firstWindowID), firstFrame)
        XCTAssertEqual(restored.windowFrame(in: secondWindowID), secondFrame)
    }

    func testResolvedWindowFramePreservesInBoundsAndClampsDisconnectedDisplays() {
        let laptop = NSRect(x: 0, y: 40, width: 1512, height: 880)
        let external = NSRect(x: 1512, y: 0, width: 2560, height: 1400)

        let normal = WindowFrame(x: 160, y: 120, width: 1040, height: 700)
        XCTAssertEqual(
            MainWindowController.resolvedWindowFrame(
                for: normal,
                availableVisibleFrames: [laptop, external],
                primaryVisibleFrame: laptop
            ),
            normal.rect
        )

        // Window saved on the external display stays there when connected.
        let onExternal = WindowFrame(x: 1800, y: 200, width: 1200, height: 820)
        XCTAssertEqual(
            MainWindowController.resolvedWindowFrame(
                for: onExternal,
                availableVisibleFrames: [laptop, external],
                primaryVisibleFrame: laptop
            ),
            onExternal.rect
        )

        // When the external display is disconnected, the window is moved back onto the primary display.
        let clampedAfterDisconnect = MainWindowController.resolvedWindowFrame(
            for: onExternal,
            availableVisibleFrames: [laptop],
            primaryVisibleFrame: laptop
        )
        XCTAssertEqual(
            clampedAfterDisconnect,
            NSRect(x: laptop.maxX - 1200, y: 100, width: 1200, height: 820)
        )

        // Oversized window from a larger display shrinks to fit the available screen.
        let huge = WindowFrame(x: 1700, y: 100, width: 2200, height: 1200)
        XCTAssertEqual(
            MainWindowController.resolvedWindowFrame(
                for: huge,
                availableVisibleFrames: [laptop],
                primaryVisibleFrame: laptop
            ),
            laptop
        )

        // Undersized window respects minimum window dimensions.
        let tiny = WindowFrame(x: 80, y: 90, width: 200, height: 150)
        XCTAssertEqual(
            MainWindowController.resolvedWindowFrame(
                for: tiny,
                availableVisibleFrames: [laptop],
                primaryVisibleFrame: laptop
            ),
            NSRect(
                x: 80,
                y: 90,
                width: MainWindowController.minimumWindowSize.width,
                height: MainWindowController.minimumWindowSize.height
            )
        )

        XCTAssertNil(
            MainWindowController.resolvedWindowFrame(
                for: WindowFrame(x: 0, y: 0, width: -10, height: 400),
                availableVisibleFrames: [laptop],
                primaryVisibleFrame: laptop
            )
        )
    }

    func testDefaultInitialContentSizeFitsComfortablyInsideLaptopDisplay() {
        let laptop = NSRect(x: 0, y: 40, width: 1512, height: 880)
        let laptopSize = MainWindowController.defaultInitialContentSize(for: laptop)
        XCTAssertLessThan(laptopSize.width, laptop.width)
        XCTAssertLessThan(laptopSize.height, laptop.height)
        XCTAssertGreaterThanOrEqual(laptopSize.width, MainWindowController.minimumWindowSize.width)
        XCTAssertGreaterThanOrEqual(laptopSize.height, MainWindowController.minimumWindowSize.height)

        let largeMonitor = NSRect(x: 0, y: 40, width: 2560, height: 1360)
        XCTAssertEqual(
            MainWindowController.defaultInitialContentSize(for: largeMonitor),
            MainWindowController.defaultContentSize
        )
    }

    func testMainWindowControllerPersistsResizeAndRestoresSavedFrame() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(persistence: persistence)
        let windowID = store.defaultWindowID

        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 40, width: 1440, height: 840)
        let targetFrame = NSRect(
            x: visibleFrame.minX + 90,
            y: visibleFrame.minY + 70,
            width: min(920, max(MainWindowController.minimumWindowSize.width, visibleFrame.width - 180)),
            height: min(620, max(MainWindowController.minimumWindowSize.height, visibleFrame.height - 140))
        )

        let firstController = MainWindowController(documentStore: store, windowID: windowID)
        XCTAssertTrue(firstController.shouldCascadeWindows)
        let firstWindow = try XCTUnwrap(firstController.window)
        firstWindow.setFrame(targetFrame, display: false)
        firstController.flushWindowFrame()

        let savedFrame = try XCTUnwrap(store.windowFrame(in: windowID))
        XCTAssertEqual(savedFrame.x, firstWindow.frame.origin.x, accuracy: 0.5)
        XCTAssertEqual(savedFrame.y, firstWindow.frame.origin.y, accuracy: 0.5)
        XCTAssertEqual(savedFrame.width, firstWindow.frame.width, accuracy: 0.5)
        XCTAssertEqual(savedFrame.height, firstWindow.frame.height, accuracy: 0.5)

        let restoredStore = makeIsolatedDocumentStore(persistence: persistence)
        try restoredStore.restorePersistedState()
        let restoredController = MainWindowController(documentStore: restoredStore, windowID: windowID)
        XCTAssertFalse(restoredController.shouldCascadeWindows)
        let restoredWindow = try XCTUnwrap(restoredController.window)
        XCTAssertEqual(restoredWindow.frame.origin.x, savedFrame.x, accuracy: 0.5)
        XCTAssertEqual(restoredWindow.frame.origin.y, savedFrame.y, accuracy: 0.5)
        XCTAssertEqual(restoredWindow.frame.width, savedFrame.width, accuracy: 0.5)
        XCTAssertEqual(restoredWindow.frame.height, savedFrame.height, accuracy: 0.5)
    }

    func testUpdatingSidebarWidthsPersistsWithoutOtherMutations() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let store = makeIsolatedDocumentStore(persistence: persistence)
        let windowID = store.defaultWindowID

        store.updateSidebarWidths(left: 264, right: 388, in: windowID)

        let restored = makeIsolatedDocumentStore(persistence: persistence)
        try restored.restorePersistedState()
        let widths = restored.sidebarWidths(in: windowID)
        XCTAssertEqual(widths.left, 264)
        XCTAssertEqual(widths.right, 388)
    }
}
