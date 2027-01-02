import AppKit
import PDFKit
import XCTest
@testable import Serein

@MainActor
final class WorkspaceLayoutStateTests: XCTestCase {
    func testClosedWindowsAreNotRestoredAndRecentDocumentsRemainAvailable() throws {
        let persistence = TestInMemoryDocumentStorePersistence()
        let recents = TestInMemoryRecentFilesStore()
        let store = makeIsolatedDocumentStore(persistence: persistence, recentFilesStore: recents)
        let original = store.defaultWindowID
        let other = store.createWindow()
        let tab = try store.open(documentAt: makePDF("closed-reader"), in: other)
        store.closeWindow(id: other)
        store.flushPersistence()
        let restored = makeIsolatedDocumentStore(persistence: persistence, recentFilesStore: recents)
        try restored.restorePersistedState()
        XCTAssertEqual(restored.windowIDs(), [original])
        XCTAssertEqual(restored.recentDocumentURLs, [tab.url])
        XCTAssertTrue(restored.sessions.isEmpty)
    }

    func testPaletteSplitsUseSurvivingComparisonReadingState() throws {
        for useURL in [false, true] {
            let store = makeIsolatedDocumentStore()
            let windowID = store.defaultWindowID
            let source = try store.open(documentAt: makePDF("palette-source-\(useURL)", pageCount: 8))
            let clonePane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: windowID))
            let cloneID = try XCTUnwrap(store.displayedSessionID(for: clonePane, in: windowID))
            let position = ReadingPosition(pageIndex: 5, point: CGPoint(x: 19, y: 110))
            setReadingState(position, scale: 1.7, sessionID: cloneID, in: store)
            store.setHorizontalPanLocked(true, for: cloneID)
            XCTAssertTrue(store.closePane(.primary, in: windowID))
            _ = try store.open(documentAt: makePDF("palette-target-\(useURL)"))
            let targetPane = store.focusedPane(in: windowID)
            let added: ReaderPane?
            if useURL {
                added = try store.splitPane(from: targetPane, layout: .stacked, documentAt: source.url, in: windowID)
            } else {
                added = store.splitPane(from: targetPane, layout: .stacked, sessionID: source.id, in: windowID)
            }
            let addedID = try XCTUnwrap(store.displayedSessionID(for: XCTUnwrap(added), in: windowID))
            let reading = try XCTUnwrap(store.session(for: addedID))
            XCTAssertEqual(reading.lastReadPosition, position)
            XCTAssertEqual(reading.zoomScale, 1.7)
            XCTAssertEqual(reading.scaleMode, .manual)
            XCTAssertTrue(reading.isHorizontalPanLocked)
            XCTAssertEqual(store.session(for: cloneID)?.lastReadPosition, position)
            XCTAssertEqual(store.session(for: source.id)?.currentPageIndex, 0)
        }
    }

    func testSplitFromAnotherWindowUsesItsFocusedCopyAndHonorsExplicitDestination() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let source = try store.open(documentAt: makePDF("palette-workspace-source", pageCount: 8))
        let clonePane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: windowID))
        let cloneID = try XCTUnwrap(store.displayedSessionID(for: clonePane, in: windowID))
        let position = ReadingPosition(pageIndex: 6, point: CGPoint(x: 30, y: 90))
        setReadingState(position, scale: 2.1, sessionID: cloneID, in: store)
        let target = store.createWindow()
        _ = try store.open(documentAt: makePDF("palette-workspace-target"), in: target)
        let pane = try XCTUnwrap(store.splitPane(from: .primary, layout: .stacked, sessionID: source.id, in: target))
        let targetID = try XCTUnwrap(store.displayedSessionID(for: pane, in: target))
        XCTAssertEqual(store.session(for: targetID)?.lastReadPosition, position)
        XCTAssertEqual(store.session(for: targetID)?.zoomScale, 2.1)

        let destination = ReadingPosition(pageIndex: 3, point: CGPoint(x: 10, y: 200))
        let explicitPane = try XCTUnwrap(store.splitPane(from: pane, layout: .sideBySide,
            sessionID: source.id, readingPosition: destination, in: target))
        let explicitID = try XCTUnwrap(store.displayedSessionID(for: explicitPane, in: target))
        XCTAssertEqual(store.session(for: explicitID)?.lastReadPosition, destination)
        XCTAssertEqual(store.session(for: explicitID)?.zoomScale, source.zoomScale)
    }

    func testSplitCopiesSourceReadingStateAndAcceptsExplicitDestination() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let source = try store.open(documentAt: makePDF("split-position", pageCount: 8))
        let sourcePosition = ReadingPosition(pageIndex: 2, point: CGPoint(x: 11, y: 67))
        setReadingState(sourcePosition, scale: 1.75, sessionID: source.id, in: store)
        store.setDisplayMode(.twoUpContinuous, for: source.id)

        let copiedPane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: windowID))
        let copiedID = try XCTUnwrap(store.displayedSessionID(for: copiedPane, in: windowID))
        XCTAssertNotEqual(copiedID, source.id)
        XCTAssertEqual(store.session(for: copiedID)?.lastReadPosition, sourcePosition)
        XCTAssertEqual(store.session(for: copiedID)?.zoomScale, 1.75)
        XCTAssertEqual(store.session(for: copiedID)?.scaleMode, .manual)
        XCTAssertEqual(store.session(for: copiedID)?.displayMode, .twoUpContinuous)

        let destination = ReadingPosition(pageIndex: 6, point: CGPoint(x: 31, y: 59))
        let targetPane = try XCTUnwrap(store.splitPane(
            from: copiedPane,
            layout: .stacked,
            readingPosition: destination,
            in: windowID
        ))
        let targetID = try XCTUnwrap(store.displayedSessionID(for: targetPane, in: windowID))
        XCTAssertEqual(Set([source.id, copiedID, targetID]).count, 3)
        XCTAssertEqual(store.session(for: targetID)?.lastReadPosition, destination)
        XCTAssertEqual(store.session(for: copiedID)?.lastReadPosition, sourcePosition)
        XCTAssertEqual(store.focusedPane(in: windowID), targetPane)
        XCTAssertEqual(store.sessions(in: windowID).map(\.id), [source.id])
        XCTAssertTrue(try store.pdfDocument(for: targetID) === store.pdfDocument(for: source.id))
    }

    func testFourPaneMixedLayoutPreservesRatiosAndSiblingsWhenClosingFocusedPane() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        _ = try store.open(documentAt: makePDF("mixed-four-panes", pageCount: 8))
        let panes = try makeFourPaneLayout(in: store, windowID: windowID)
        let originalLayout = try XCTUnwrap(store.readerLayout(in: windowID))
        guard case let .split(rootID, rootDirection, _, left, right) = originalLayout,
              case let .split(leftID, leftDirection, _, leftFirst, leftSecond) = left,
              case let .split(rightID, rightDirection, _, rightFirst, rightSecond) = right else {
            return XCTFail("Splitting each side must keep two nested branches.")
        }
        XCTAssertEqual(rootDirection, .sideBySide)
        XCTAssertEqual(leftDirection, .stacked)
        XCTAssertEqual(rightDirection, .stacked)
        XCTAssertEqual(leftFirst, .pane(.primary))
        XCTAssertEqual(leftSecond, .pane(panes.leftBottom))
        XCTAssertEqual(rightFirst, .pane(panes.rightTop))
        XCTAssertEqual(rightSecond, .pane(panes.rightBottom))
        XCTAssertEqual(Set(store.readerPanes(in: windowID).compactMap(\.sessionID)).count, 4)

        store.updateSplitRatio(0.4, splitID: rootID, in: windowID)
        store.updateSplitRatio(0.3, splitID: leftID, in: windowID)
        store.updateSplitRatio(0.65, splitID: rightID, in: windowID)
        let preservedLeft = ReaderLayoutNode.split(
            id: leftID, layout: .stacked, ratio: 0.3, first: leftFirst, second: leftSecond
        )
        let expectedLayout = ReaderLayoutNode.split(
            id: rootID,
            layout: .sideBySide,
            ratio: 0.4,
            first: preservedLeft,
            second: .split(id: rightID, layout: .stacked, ratio: 0.65, first: rightFirst, second: rightSecond)
        )
        XCTAssertEqual(store.readerLayout(in: windowID), expectedLayout)

        let survivingIDs = Dictionary(uniqueKeysWithValues: store.readerPanes(in: windowID)
            .filter { $0.id != panes.rightBottom }
            .map { ($0.id, $0.sessionID) })
        store.setFocusedPane(panes.rightBottom, in: windowID)
        store.togglePaneZoom(in: windowID)
        XCTAssertEqual(store.zoomedPane(in: windowID), panes.rightBottom)
        XCTAssertEqual(store.readerLayout(in: windowID), expectedLayout)
        store.togglePaneZoom(in: windowID)
        XCTAssertNil(store.zoomedPane(in: windowID))
        XCTAssertEqual(store.readerLayout(in: windowID), expectedLayout)

        XCTAssertTrue(store.closePane(panes.rightBottom, in: windowID))
        XCTAssertEqual(store.readerLayout(in: windowID), .split(
            id: rootID, layout: .sideBySide, ratio: 0.4, first: preservedLeft, second: rightFirst
        ))
        XCTAssertEqual(Set(store.readerPanes(in: windowID).map(\.id)), Set(survivingIDs.keys))
        XCTAssertTrue(store.readerPanes(in: windowID).contains { $0.id == store.focusedPane(in: windowID) })
        for (pane, sessionID) in survivingIDs {
            XCTAssertEqual(store.displayedSessionID(for: pane, in: windowID), sessionID)
        }

        XCTAssertTrue(store.closePane(panes.leftBottom, in: windowID))
        XCTAssertTrue(store.closePane(panes.rightTop, in: windowID))
        XCTAssertEqual(store.readerLayout(in: windowID), .pane(.primary))
        XCTAssertFalse(store.closePane(.primary, in: windowID))
        XCTAssertEqual(store.readerPanes(in: windowID).count, 1)
    }

    func testTabAndMRUReplaceOnlyTheFocusedPaneAndFocusVisibleDocuments() throws {
        let store = makeIsolatedDocumentStore()
        let window = store.defaultWindowID
        let b = try store.open(documentAt: makePDF("tab-B", pageCount: 6))
        let a = try store.open(documentAt: makePDF("tab-A", pageCount: 6))
        let right = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: window))
        let clone = try XCTUnwrap(store.activeSessionID(in: window))
        let tree = store.readerLayout(in: window)
        store.activateTab(sessionID: b.id, in: window)
        XCTAssertNil(store.session(for: clone))
        XCTAssertEqual(store.readerPanes(in: window).compactMap(\.sessionID), [a.id, b.id])
        store.activateTab(sessionID: a.id, in: window)
        XCTAssertEqual(store.focusedPane(in: window), .primary)
        XCTAssertEqual(store.displayedSessionID(for: right, in: window), b.id)
        XCTAssertEqual(store.recentDocumentEntries(in: window).map(\.id), [a.id, b.id])
        XCTAssertEqual(store.readerLayout(in: window), tree)
    }

    func testPlainTabActivationLeavesAndRestoresEntireLayoutGroup() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let grouped = try store.open(documentAt: makePDF("grouped-document", pageCount: 8))
        _ = try makeFourPaneLayout(in: store, windowID: windowID)
        let groupedLayout = try XCTUnwrap(store.readerLayout(in: windowID))
        let groupedSessions = store.readerPanes(in: windowID).compactMap(\.sessionID)

        let other = try store.open(documentAt: makePDF("outside-group"), in: windowID)
        store.activate(sessionID: other.id, in: windowID)
        XCTAssertEqual(store.readerPanes(in: windowID).compactMap(\.sessionID), [other.id])
        XCTAssertFalse(store.isSplitEnabled(in: windowID))

        store.activate(sessionID: grouped.id, in: windowID)
        XCTAssertEqual(store.readerLayout(in: windowID), groupedLayout)
        XCTAssertEqual(store.readerPanes(in: windowID).compactMap(\.sessionID), groupedSessions)
        XCTAssertTrue(store.isSplitEnabled(in: windowID))
        XCTAssertEqual(store.sessions(in: windowID).map(\.id), [grouped.id, other.id])
    }

    func testRestartRestoresAllPanePositionsAndSecondWindowForSamePDF() throws {
        let suiteName = "SereinTests.WorkspaceLayout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = makePersistedStore(defaults: defaults)
        let windowID = store.defaultWindowID
        let url = try makePDF("persisted-shared-panes", pageCount: 12)
        let source = try store.open(documentAt: url, in: windowID)
        let panes = try makeFourPaneLayout(in: store, windowID: windowID)
        let paneSessionIDs = store.readerPanes(in: windowID).compactMap(\.sessionID)
        let originalLayout = try XCTUnwrap(store.readerLayout(in: windowID))
        guard case let .split(splitID, _, _, _, _) = originalLayout else {
            return XCTFail("Expected a split layout.")
        }
        store.updateSplitRatio(0.37, splitID: splitID, in: windowID)
        store.setFocusedPane(panes.rightBottom, in: windowID)
        let expectedLayout = try XCTUnwrap(store.readerLayout(in: windowID))

        for (index, sessionID) in paneSessionIDs.enumerated() {
            setReadingState(
                ReadingPosition(pageIndex: index + 1, point: CGPoint(x: 10 + index, y: 90 - index)),
                scale: 1 + CGFloat(index) / 4,
                sessionID: sessionID,
                in: store
            )
        }
        let expectedSessions = try paneSessionIDs.map { try XCTUnwrap(store.session(for: $0)) }
        let secondWindow = store.createWindow()
        let independent = try store.open(documentAt: url, in: secondWindow)
        let independentPosition = ReadingPosition(pageIndex: 10, point: CGPoint(x: 53, y: 107))
        setReadingState(independentPosition, scale: 2.5, sessionID: independent.id, in: store)
        store.togglePaneZoom(in: windowID)
        XCTAssertEqual(store.zoomedPane(in: windowID), panes.rightBottom)
        store.flushPersistence()

        let restored = makePersistedStore(defaults: defaults)
        try restored.restorePersistedState()
        XCTAssertEqual(restored.readerLayout(in: windowID), expectedLayout)
        XCTAssertEqual(restored.focusedPane(in: windowID), panes.rightBottom)
        XCTAssertNil(restored.zoomedPane(in: windowID))
        XCTAssertEqual(restored.readerPanes(in: windowID).compactMap(\.sessionID), paneSessionIDs)
        XCTAssertEqual(restored.sessions(in: windowID).map(\.id), [source.id])
        for expected in expectedSessions {
            let actual = try XCTUnwrap(restored.session(for: expected.id))
            XCTAssertEqual(actual.lastReadPosition, expected.lastReadPosition)
            XCTAssertEqual(actual.zoomScale, expected.zoomScale)
            XCTAssertEqual(actual.scaleMode, expected.scaleMode)
        }

        XCTAssertEqual(restored.sessions(in: secondWindow).map(\.id), [independent.id])
        XCTAssertEqual(restored.session(for: independent.id)?.lastReadPosition, independentPosition)
        XCTAssertEqual(restored.session(for: independent.id)?.zoomScale, 2.5)
        XCTAssertTrue(try restored.pdfDocument(for: independent.id) === restored.pdfDocument(for: source.id))
        restored.flushPersistence()
    }

    func testURLSplitAddsOnlyRequestedBranchWithoutSwitchingSourceGroup() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let source = try store.open(documentAt: makePDF("url-split-source", pageCount: 8))
        let panes = try makeFourPaneLayout(in: store, windowID: windowID)
        let layoutBefore = try XCTUnwrap(store.readerLayout(in: windowID))
        let paneSessionsBefore = Dictionary(uniqueKeysWithValues: store.readerPanes(in: windowID)
            .map { ($0.id, $0.sessionID) })
        let targetURL = try makePDF("url-split-target", pageCount: 8)

        let addedPane = try XCTUnwrap(store.splitPane(
            from: panes.rightBottom, layout: .sideBySide, documentAt: targetURL, in: windowID
        ))
        let addedID = try XCTUnwrap(store.displayedSessionID(for: addedPane, in: windowID))
        let targetTab = try XCTUnwrap(store.sessions(in: windowID).first { $0.url == targetURL })
        let layoutAfter = try XCTUnwrap(store.readerLayout(in: windowID))
        XCTAssertEqual(layoutAfter.removing(addedPane), layoutBefore)
        XCTAssertEqual(store.readerPanes(in: windowID).count, 5)
        XCTAssertEqual(store.focusedPane(in: windowID), addedPane)
        XCTAssertEqual(store.sessions(in: windowID).map(\.id), [source.id, targetTab.id])
        XCTAssertEqual(addedID, targetTab.id)
        XCTAssertFalse(paneSessionsBefore.values.contains { $0 == addedID })
        XCTAssertTrue(try store.pdfDocument(for: addedID) === store.pdfDocument(for: targetTab.id))
        for (pane, sessionID) in paneSessionsBefore {
            XCTAssertEqual(store.displayedSessionID(for: pane, in: windowID), sessionID)
        }

        let missingURL = targetURL.deletingLastPathComponent().appendingPathComponent("missing.pdf")
        XCTAssertThrowsError(try store.splitPane(
            from: addedPane, layout: .stacked, documentAt: missingURL, in: windowID
        ))
        XCTAssertEqual(store.readerLayout(in: windowID), layoutAfter)
        XCTAssertEqual(store.sessions(in: windowID).map(\.id), [source.id, targetTab.id])
        let targetPosition = ReadingPosition(pageIndex: 3, point: CGPoint(x: 21, y: 84))
        setReadingState(targetPosition, scale: 1.6, sessionID: addedID, in: store)
        XCTAssertTrue(store.closePane(addedPane, in: windowID))
        XCTAssertEqual(store.readerLayout(in: windowID), layoutBefore)
        store.activateTab(sessionID: targetTab.id, in: windowID)
        XCTAssertEqual(store.activeSessionID(in: windowID), targetTab.id)
        XCTAssertEqual(store.activeSession(in: windowID)?.lastReadPosition, targetPosition)
        XCTAssertEqual(store.activeSession(in: windowID)?.zoomScale, 1.6)
    }

    func testOpeningPDFInNewWindowKeepsOriginalLayoutAndIndependentViewport() throws {
        let store = makeIsolatedDocumentStore()
        let sourceWindowID = store.defaultWindowID
        let source = try store.open(documentAt: makePDF("new-window-shared", pageCount: 10))
        let panes = try makeFourPaneLayout(in: store, windowID: sourceWindowID)
        let sourceLayout = try XCTUnwrap(store.readerLayout(in: sourceWindowID))
        let focusedSessionID = try XCTUnwrap(store.displayedSessionID(for: panes.rightBottom, in: sourceWindowID))
        let sourcePosition = ReadingPosition(pageIndex: 3, point: CGPoint(x: 13, y: 97))
        setReadingState(sourcePosition, scale: 1.4, sessionID: focusedSessionID, in: store)
        store.setFocusedPane(panes.rightBottom, in: sourceWindowID)

        let destinationWindowID = store.createWindow(copyingFrom: sourceWindowID)
        let destination = try store.open(documentAt: source.url, in: destinationWindowID)
        let destinationPosition = ReadingPosition(pageIndex: 8, point: CGPoint(x: 43, y: 71))
        setReadingState(destinationPosition, scale: 2.1, sessionID: destination.id, in: store)

        XCTAssertNotEqual(destination.id, source.id)
        XCTAssertEqual(store.readerLayout(in: sourceWindowID), sourceLayout)
        XCTAssertEqual(store.focusedPane(in: sourceWindowID), panes.rightBottom)
        XCTAssertEqual(store.sessions(in: sourceWindowID).map(\.id), [source.id])
        XCTAssertEqual(store.sessions(in: destinationWindowID).map(\.id), [destination.id])
        XCTAssertEqual(store.readerPanes(in: destinationWindowID).compactMap(\.sessionID), [destination.id])
        XCTAssertEqual(store.session(for: focusedSessionID)?.lastReadPosition, sourcePosition)
        XCTAssertEqual(store.session(for: focusedSessionID)?.zoomScale, 1.4)
        XCTAssertEqual(store.session(for: destination.id)?.lastReadPosition, destinationPosition)
        XCTAssertEqual(store.session(for: destination.id)?.zoomScale, 2.1)
        XCTAssertTrue(try store.pdfDocument(for: destination.id) === store.pdfDocument(for: focusedSessionID))
        store.setDirty(true, for: destination.id)
        XCTAssertTrue(store.session(for: source.id)?.isDirty == true)
        XCTAssertTrue(store.session(for: focusedSessionID)?.isDirty == true)
    }

    func testRestoredDuplicateURLSplitRoundTripsInSchemaThree() throws {
        let suiteName = "SereinTests.LegacyWorkspace.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let url = try makePDF("legacy-same-url", pageCount: 10)
        let windowID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let persisted = PersistedDocumentStoreState(
            sessions: [
                .init(id: firstID, url: url, readingState: readingState(for: url)),
                .init(id: secondID, url: url, readingState: readingState(for: url)),
            ],
            workspaceWindows: [.init(
                id: windowID,
                sessionIDs: [firstID, secondID],
                tabPresentationMode: .horizontalTitlebar,
                isLeftSidebarVisible: false,
                isRightSidebarVisible: true,
                isSplitEnabled: true,
                primarySessionID: firstID,
                secondarySessionID: secondID,
                focusedPane: .secondary
            )]
        )
        defaults.set(try JSONEncoder().encode(persisted), forKey: UserDefaultsDocumentStorePersistence.stateKey)
        let store = makePersistedStore(defaults: defaults)
        try store.restorePersistedState()
        XCTAssertEqual(store.sessions(in: windowID).map(\.id), [firstID, secondID])
        XCTAssertEqual(store.displayedSessionID(for: .primary, in: windowID), firstID)
        XCTAssertEqual(store.displayedSessionID(for: .secondary, in: windowID), secondID)
        XCTAssertEqual(store.focusedPane(in: windowID), .secondary)
        XCTAssertTrue(store.isSplitEnabled(in: windowID))
        let migratedLayout = try XCTUnwrap(store.readerLayout(in: windowID))
        let firstPosition = ReadingPosition(pageIndex: 1, point: CGPoint(x: 11, y: 101))
        let secondPosition = ReadingPosition(pageIndex: 7, point: CGPoint(x: 37, y: 79))
        setReadingState(firstPosition, scale: 1.2, sessionID: firstID, in: store)
        setReadingState(secondPosition, scale: 1.9, sessionID: secondID, in: store)
        store.flushPersistence()

        let savedData = try XCTUnwrap(defaults.data(forKey: UserDefaultsDocumentStorePersistence.stateKey))
        let savedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        XCTAssertEqual(savedJSON["schemaVersion"] as? Int, 3)
        let savedState = try JSONDecoder().decode(PersistedDocumentStoreState.self, from: savedData)
        XCTAssertEqual(Set(savedState.sessions.map(\.id)), [firstID, secondID])
        XCTAssertEqual(savedState.workspaceWindows.first?.id, windowID)

        let restored = makePersistedStore(defaults: defaults)
        try restored.restorePersistedState()
        XCTAssertEqual(restored.readerLayout(in: windowID), migratedLayout)
        XCTAssertEqual(restored.sessions(in: windowID).map(\.id), [firstID, secondID])
        XCTAssertEqual(restored.displayedSessionID(for: .primary, in: windowID), firstID)
        XCTAssertEqual(restored.displayedSessionID(for: .secondary, in: windowID), secondID)
        XCTAssertEqual(restored.focusedPane(in: windowID), .secondary)
        XCTAssertEqual(restored.session(for: firstID)?.lastReadPosition, firstPosition)
        XCTAssertEqual(restored.session(for: secondID)?.lastReadPosition, secondPosition)
        XCTAssertEqual(restored.session(for: firstID)?.zoomScale, 1.2)
        XCTAssertEqual(restored.session(for: secondID)?.zoomScale, 1.9)
        XCTAssertTrue(try restored.pdfDocument(for: firstID) === restored.pdfDocument(for: secondID))
        restored.setFocusedPane(.primary, in: windowID)
        restored.activateTab(sessionID: secondID, in: windowID)
        XCTAssertEqual(restored.focusedPane(in: windowID), .secondary)
        restored.flushPersistence()
    }

    func testReturningToSamePDFLayoutRestoresPreviouslyFocusedRightPane() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let source = try store.open(documentAt: makePDF("remember-group-focus", pageCount: 8))
        let panes = try makeFourPaneLayout(in: store, windowID: windowID)
        let rightSessionID = try XCTUnwrap(store.displayedSessionID(for: panes.rightBottom, in: windowID))
        let position = ReadingPosition(pageIndex: 5, point: CGPoint(x: 31, y: 67))
        setReadingState(position, scale: 1.75, sessionID: rightSessionID, in: store)
        store.setFocusedPane(panes.rightBottom, in: windowID)
        let expectedLayout = try XCTUnwrap(store.readerLayout(in: windowID))

        let other = try store.open(documentAt: makePDF("remember-group-outside"), in: windowID)
        store.activateTab(sessionID: other.id, in: windowID)
        XCTAssertEqual(store.activeSessionID(in: windowID), other.id)
        store.activateTab(sessionID: source.id, in: windowID)

        XCTAssertEqual(store.readerLayout(in: windowID), expectedLayout)
        XCTAssertEqual(store.focusedPane(in: windowID), panes.rightBottom)
        XCTAssertEqual(store.activeSessionID(in: windowID), rightSessionID)
        XCTAssertEqual(store.session(for: rightSessionID)?.lastReadPosition, position)
        XCTAssertEqual(store.session(for: rightSessionID)?.zoomScale, 1.75)
        store.activateTab(sessionID: source.id, in: windowID)
        XCTAssertEqual(store.focusedPane(in: windowID), panes.rightBottom)
    }

    func testPaneNumberLabelIsBorderlessAndFormatsSingleAndMultipleNumbers() {
        let label = PaneNumberLabel(labelWithString: "")
        label.configure([1], focused: 1)
        XCTAssertFalse(label.isHidden)
        XCTAssertFalse(label.drawsBackground)
        XCTAssertNil(label.layer?.backgroundColor)
        XCTAssertEqual(label.stringValue, "1")
        XCTAssertEqual(label.integerValue, 1)

        label.configure([1, 3], focused: 3)
        XCTAssertEqual(label.stringValue, "1·3")

        label.configure([], focused: nil)
        XCTAssertTrue(label.isHidden)
    }

    func testPaneDropZoneGeometryCoversAllEdgesCenterAndSpaceLimits() {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 40, y: 300), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: true),
            .left
        )
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 760, y: 300), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: true),
            .right
        )
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 400, y: 40), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: true),
            .top
        )
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 400, y: 560), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: true),
            .bottom
        )
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 400, y: 300), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: true),
            .center
        )
        XCTAssertNil(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 400, y: 300), in: bounds,
                                        canSplitSideBySide: true, canSplitStacked: true, allowsCenter: false)
        )
        XCTAssertEqual(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 40, y: 300), in: bounds,
                                        canSplitSideBySide: false, canSplitStacked: true, allowsCenter: true),
            .center
        )
        XCTAssertNil(
            ReaderPaneGeometry.dropZone(at: NSPoint(x: 40, y: 300), in: bounds,
                                        canSplitSideBySide: false, canSplitStacked: true, allowsCenter: false)
        )
    }

    func testDropSessionSupportsDirectionalAndCrossWindowSplits() throws {
        let store = makeIsolatedDocumentStore()
        let windowA = store.defaultWindowID
        let first = try store.open(documentAt: makePDF("drop-first"), in: windowA)
        let second = try store.open(documentAt: makePDF("drop-second"), in: windowA)
        store.activateTab(sessionID: first.id, in: windowA)

        // Drop second onto the left edge -> second becomes pane 1 (before primary).
        XCTAssertTrue(store.dropSession(second.id, from: windowA, onto: .primary, zone: .left, in: windowA))
        let leftPanes = store.readerPanes(in: windowA)
        XCTAssertEqual(leftPanes.count, 2)
        XCTAssertEqual(
            store.publicSessionID(forDisplayedSessionID: try XCTUnwrap(leftPanes[0].sessionID), in: windowA),
            second.id
        )
        XCTAssertEqual(leftPanes[1].id, .primary)
        XCTAssertEqual(leftPanes[1].sessionID, first.id)

        // Drop first onto the top edge of primary -> independent comparison clone above primary.
        XCTAssertTrue(store.dropSession(first.id, from: windowA, onto: .primary, zone: .top, in: windowA))
        let topPanes = store.readerPanes(in: windowA)
        XCTAssertEqual(topPanes.count, 3)
        XCTAssertEqual(topPanes[2].id, .primary)
        XCTAssertEqual(
            store.publicSessionID(forDisplayedSessionID: try XCTUnwrap(topPanes[1].sessionID), in: windowA),
            first.id
        )

        // Cross-window drop onto right edge moves tab out of windowB and splits windowA.
        let windowB = store.createWindow()
        let third = try store.open(documentAt: makePDF("drop-third"), in: windowB)
        let fourth = try store.open(documentAt: makePDF("drop-fourth"), in: windowB)
        XCTAssertTrue(store.dropSession(third.id, from: windowB, onto: .primary, zone: .right, in: windowA))
        XCTAssertEqual(store.sessions(in: windowB).map(\.id), [fourth.id])
        XCTAssertTrue(store.sessions(in: windowA).contains(where: { $0.id == third.id }))
        let afterCrossWindow = store.readerPanes(in: windowA)
        XCTAssertEqual(afterCrossWindow.count, 4)
        XCTAssertEqual(afterCrossWindow.last?.sessionID, third.id)

        // Center drop replaces target pane without changing split structure.
        XCTAssertTrue(store.dropSession(second.id, from: windowA, onto: .primary, zone: .center, in: windowA))
        XCTAssertEqual(store.readerPanes(in: windowA).count, 4)
        XCTAssertEqual(
            store.publicSessionID(forDisplayedSessionID: try XCTUnwrap(store.displayedSessionID(for: .primary, in: windowA)), in: windowA),
            second.id
        )
    }

    func testWorkspaceTabDropRejectsCenterOnSameDocumentAndSplitsOnEdge() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let first = try store.open(documentAt: makePDF("ws-drop-first"), in: windowID)
        let second = try store.open(documentAt: makePDF("ws-drop-second"), in: windowID)
        store.activateTab(sessionID: first.id, in: windowID)

        let workspace = ReaderWorkspaceViewController(documentStore: store, windowID: windowID)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = workspace
        window.setContentSize(NSSize(width: 900, height: 640))
        window.layoutIfNeeded()
        defer { window.close() }

        let bounds = NSRect(x: 0, y: 0, width: 900, height: 640)
        let samePayload = TabDragPayload(sourceWindowID: windowID, sessionID: first.id)
        let otherPayload = TabDragPayload(sourceWindowID: windowID, sessionID: second.id)

        XCTAssertNil(workspace.evaluateTabDrop(samePayload, at: NSPoint(x: 450, y: 320), in: bounds, pane: .primary))
        XCTAssertEqual(workspace.evaluateTabDrop(samePayload, at: NSPoint(x: 850, y: 320), in: bounds, pane: .primary), .right)
        XCTAssertEqual(workspace.evaluateTabDrop(otherPayload, at: NSPoint(x: 450, y: 320), in: bounds, pane: .primary), .center)

        XCTAssertTrue(workspace.performTabDrop(otherPayload, onto: .primary, zone: .left))
        let panes = store.readerPanes(in: windowID)
        XCTAssertEqual(panes.count, 2)
        if panes.count == 2 {
            XCTAssertEqual(
                store.publicSessionID(forDisplayedSessionID: try XCTUnwrap(panes[0].sessionID), in: windowID),
                second.id
            )
            XCTAssertEqual(panes[1].id, .primary)
        }
    }

    func testMovePaneSwapsAndReDocksPanesInSplitTree() throws {
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let first = try store.open(documentAt: makePDF("pane-swap-first"), in: windowID)
        let second = try store.open(documentAt: makePDF("pane-swap-second"), in: windowID)
        store.activateTab(sessionID: first.id, in: windowID)
        let rightPane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, sessionID: second.id, in: windowID))

        // Swap center: [primary | rightPane] -> [rightPane | primary]
        XCTAssertTrue(store.movePane(rightPane, onto: .primary, zone: .center, in: windowID))
        XCTAssertEqual(store.readerPanes(in: windowID).map(\.id), [rightPane, .primary])
        XCTAssertEqual(store.focusedPane(in: windowID), rightPane)

        // Move rightPane onto primary's bottom -> stacked [primary / rightPane]
        XCTAssertTrue(store.movePane(rightPane, onto: .primary, zone: .bottom, in: windowID))
        if case let .split(_, layout, _, .pane(top), .pane(bottom)) = store.readerLayout(in: windowID) {
            XCTAssertEqual(layout, .stacked)
            XCTAssertEqual(top, .primary)
            XCTAssertEqual(bottom, rightPane)
        } else {
            XCTFail("Expected stacked split after moving pane to bottom")
        }

        // Redundant move to the same edge is a no-op.
        XCTAssertFalse(store.movePane(rightPane, onto: .primary, zone: .bottom, in: windowID))
    }

    func testStatusBarShowsDragHandleOnHoverZoomIndicatorAndGlassSurface() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let first = try store.open(documentAt: makePDF("status-first", pageCount: 12), in: windowID)
        let second = try store.open(documentAt: makePDF("status-second", pageCount: 8), in: windowID)
        store.activateTab(sessionID: first.id, in: windowID)
        let rightPane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, sessionID: second.id, in: windowID))

        let workspace = ReaderWorkspaceViewController(documentStore: store, windowID: windowID)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = workspace
        window.setContentSize(NSSize(width: 920, height: 640))
        window.layoutIfNeeded()
        defer { window.close() }

        let primaryReader = workspace.primaryReaderViewController
        let container = primaryReader.pdfContainerView
        XCTAssertTrue(container.testingDragHandle.isHidden)
        XCTAssertTrue(container.testingZoomButton.isHidden)

        // Hover reveals in-place drag overlay without changing status bar width.
        let baseWidth = container.statusBar.frame.width
        container.testingSetStatusBarHovered(true)
        window.layoutIfNeeded()
        XCTAssertFalse(container.testingDragHandle.isHidden)
        XCTAssertEqual(container.statusBar.frame.width, baseWidth, accuracy: 0.5)
        container.pageCounterView.beginEditing()
        XCTAssertTrue(container.testingDragHandle.isHidden)
        container.pageCounterView.cancelEditing()
        XCTAssertFalse(container.testingDragHandle.isHidden)
        container.testingSetStatusBarHovered(false)
        XCTAssertTrue(container.testingDragHandle.isHidden)

        // Evaluating pane drag from rightPane onto primary center returns .center, and onto itself returns nil.
        let panePayload = PaneDragPayload(windowID: windowID, pane: rightPane)
        let bounds = NSRect(x: 0, y: 0, width: 450, height: 640)
        XCTAssertEqual(workspace.evaluatePaneDrop(panePayload, at: NSPoint(x: 225, y: 320), in: bounds, targetPane: .primary), .center)
        XCTAssertEqual(workspace.evaluatePaneDrop(panePayload, at: NSPoint(x: 225, y: 600), in: bounds, targetPane: .primary), .bottom)
        XCTAssertNil(workspace.evaluatePaneDrop(panePayload, at: NSPoint(x: 225, y: 320), in: bounds, targetPane: rightPane))

        // Zooming focused pane (now pane 1 after beginEditing) shows zoom indicator even when page counter is hidden.
        workspace.togglePaneZoom()
        window.layoutIfNeeded()
        let zoomedContainer = workspace.activeReaderViewController().pdfContainerView
        zoomedContainer.testingSetStatusBarHovered(true)
        XCTAssertTrue(zoomedContainer.testingDragHandle.isHidden)
        XCTAssertTrue(zoomedContainer.testingDragCatcher.isHidden)
        XCTAssertFalse(zoomedContainer.testingZoomButton.isHidden)
        XCTAssertNotNil(zoomedContainer.testingZoomButton.image)
        XCTAssertTrue(zoomedContainer.testingZoomButton.title.isEmpty)

        var config = store.appConfiguration
        config.reader.showPageCounter = false
        store.updateAppConfiguration(config)
        window.layoutIfNeeded()
        XCTAssertFalse(zoomedContainer.statusBar.isHidden)
        XCTAssertFalse(zoomedContainer.testingZoomButton.isHidden)
        XCTAssertEqual(zoomedContainer.statusBar.frame.width, zoomedContainer.statusBar.frame.height, accuracy: 0.5)
        XCTAssertEqual(zoomedContainer.testingStatusBarContextMenu?.items.count, 2)

        // Clicking zoom button restores split; with page counter hidden, split pane still keeps circular badge & drag.
        zoomedContainer.testingZoomButton.performClick(nil)
        window.layoutIfNeeded()
        XCTAssertNil(store.zoomedPane(in: windowID))
        XCTAssertFalse(zoomedContainer.statusBar.isHidden)
        XCTAssertEqual(zoomedContainer.statusBar.frame.width, zoomedContainer.statusBar.frame.height, accuracy: 0.5)
        zoomedContainer.testingSetStatusBarHovered(true)
        XCTAssertFalse(zoomedContainer.testingDragHandle.isHidden)
        XCTAssertFalse(zoomedContainer.testingDragCatcher.isHidden)
        XCTAssertEqual(zoomedContainer.testingStatusBarContextMenu?.items.count, 5)

        if #available(macOS 26.0, *) {
            config.layout.glassEnabled = true
            store.updateAppConfiguration(config)
            workspace.refreshThemeAppearance()
            XCTAssertNotNil(zoomedContainer.statusBar.subviews.first { $0 is NSGlassEffectView })

            config.layout.glassEnabled = false
            store.updateAppConfiguration(config)
            workspace.refreshThemeAppearance()
            XCTAssertNil(zoomedContainer.statusBar.subviews.first { $0 is NSGlassEffectView })
        }
    }

    func testInterruptedPaneTransitionsKeepLiveReadersAtFinalGeometry() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        _ = try store.open(documentAt: makePDF("pane-motion", pageCount: 8), in: windowID)
        let workspace = ReaderWorkspaceViewController(documentStore: store, windowID: windowID)
        let window = NSWindow(contentViewController: workspace)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 820, height: 560))
        window.layoutIfNeeded()
        workspace.showSplitPicker(layout: .stacked)
        XCTAssertTrue(workspace.cancelSplitPicker())
        XCTAssertTrue(workspace.splitActivePane(layout: .sideBySide))
        let focused = workspace.activeReaderViewController()
        let sibling = workspace.primaryReaderViewController
        let split = try XCTUnwrap(workspace.testingSplitView as? ReaderSplitHostView)
        let originalSize = sibling.view.bounds.size
        XCTAssertTrue(focused.goToPage(4))
        let before = try XCTUnwrap(focused.currentPosition)

        // Do not spin the run loop between actions. The next command must
        // already see the final layout without waiting for animation completion.
        workspace.togglePaneZoom()
        XCTAssertEqual(focused.currentPosition?.pageIndex, before.pageIndex)
        XCTAssertEqual(focused.view.bounds.width, workspace.view.bounds.width, accuracy: 1)
        XCTAssertEqual(sibling.view.bounds.size, originalSize)
        workspace.togglePaneZoom()
        XCTAssertEqual(focused.currentPosition?.pageIndex, before.pageIndex)
        XCTAssertTrue(focused.view.superview?.superview === split)
        XCTAssertTrue(workspace.swapFocusedPane(direction: .left))
        XCTAssertTrue(split.subviews.first === focused.view.superview)

        split.ratio = 0.4
        split.resizeSubviews(withOldSize: split.bounds.size)
        split.onRatioChanged?(split.splitID, split.ratio)
        XCTAssertEqual(focused.currentPosition?.pageIndex, before.pageIndex)
        split.onResetRatio?(split.splitID)
        XCTAssertEqual(split.subviews[0].frame.width, split.subviews[1].frame.width, accuracy: 1)
        workspace.togglePaneZoom()
        XCTAssertEqual(focused.currentPosition?.pageIndex, before.pageIndex)
        workspace.exitSplit()
        window.layoutIfNeeded()
        XCTAssertNil(workspace.testingSplitView)
        XCTAssertNil(store.zoomedPane(in: windowID))
        let remaining = workspace.activeReaderViewController()
        XCTAssertEqual(remaining.view.bounds.width, workspace.view.bounds.width, accuracy: 1)
        XCTAssertEqual(remaining.currentPosition?.pageIndex, before.pageIndex)
        XCTAssertTrue(window.firstResponder === remaining.pdfView)

        // Closing a pane discards its viewport instead of adopting it.
        XCTAssertTrue(workspace.splitActivePane(layout: .stacked))
        XCTAssertTrue(workspace.activeReaderViewController().goToPage(1))
        XCTAssertTrue(workspace.closeFocusedPane())
        XCTAssertEqual(remaining.currentPosition?.pageIndex, before.pageIndex)
    }

    func testSwapFocusedPaneAndEqualizeSplitRatios() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let windowID = store.defaultWindowID
        let first = try store.open(documentAt: makePDF("swap-key-first"), in: windowID)
        let second = try store.open(documentAt: makePDF("swap-key-second"), in: windowID)
        store.activateTab(sessionID: first.id, in: windowID)
        let rightPane = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, sessionID: second.id, in: windowID))
        if case let .split(id, _, _, _, _) = store.readerLayout(in: windowID) {
            store.updateSplitRatio(0.32, splitID: id, in: windowID)
        }

        let workspace = ReaderWorkspaceViewController(documentStore: store, windowID: windowID)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = workspace
        window.setContentSize(NSSize(width: 920, height: 640))
        window.layoutIfNeeded()
        defer { window.close() }

        // Equalize resets custom 0.32 ratio back to 0.5.
        workspace.equalizeSplitRatios()
        if case let .split(_, _, ratio, _, _) = store.readerLayout(in: windowID) {
            XCTAssertEqual(ratio, 0.5, accuracy: 0.001)
        } else {
            XCTFail("Expected split root")
        }

        // Focused rightPane swaps left with primary.
        XCTAssertTrue(workspace.swapFocusedPane(direction: .left))
        XCTAssertEqual(store.readerPanes(in: windowID).map(\.id), [rightPane, .primary])
        XCTAssertEqual(store.focusedPane(in: windowID), rightPane)
    }

    func testSplitArrowFocusAndSwapShortcutsRespectSplitState() throws {
        _ = NSApplication.shared
        var isSplit = false
        var focusedDirections: [String] = []
        var swappedDirections: [String] = []
        let controller = ReaderShortcutsController(
            shortcutsProvider: { AppConfiguration.Shortcuts.default.bindings },
            handlerProvider: {
                [
                    .focusPaneLeft: { focusedDirections.append("left") },
                    .focusPaneRight: { focusedDirections.append("right") },
                    .swapPaneLeft: { swappedDirections.append("left") },
                    .swapPaneUp: { swappedDirections.append("up") },
                ]
            },
            isSplitEnabledProvider: { _ in isSplit }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let optLeft = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.option], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F702}", charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123
        )!
        let cmdLeft = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F702}", charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123
        )!
        let cmdUp = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: window.windowNumber, context: nil,
            characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}", isARepeat: false, keyCode: 126
        )!

        // Single-pane reading passes arrow shortcuts through natively.
        XCTAssertFalse(controller.handleShortcutEvent(for: optLeft, in: window))
        XCTAssertFalse(controller.handleShortcutEvent(for: cmdLeft, in: window))

        // Split reading routes Option+Arrow to focus and Command+Arrow to swap.
        isSplit = true
        XCTAssertTrue(controller.handleShortcutEvent(for: optLeft, in: window))
        XCTAssertTrue(controller.handleShortcutEvent(for: cmdLeft, in: window))
        XCTAssertTrue(controller.handleShortcutEvent(for: cmdUp, in: window))
        XCTAssertEqual(focusedDirections, ["left"])
        XCTAssertEqual(swappedDirections, ["left", "up"])
    }

    private func makePDF(_ name: String, pageCount: Int = 1) throws -> URL {
        try TestPDFFixtures.makeBlankPDF(named: name, pageCount: pageCount)
    }

    private func readingState(for url: URL) -> PersistedReadingState {
        PersistedReadingState(
            url: url, displayMode: .singlePageContinuous, scaleMode: .manual,
            scaleFactor: 1, readingPosition: .pdf(.zero)
        )
    }

    private func makePersistedStore(defaults: UserDefaults) -> DocumentStore {
        DocumentStore(
            persistence: UserDefaultsDocumentStorePersistence(userDefaults: defaults, debounceInterval: 0),
            readingStateStore: UserDefaultsReadingStateStore(userDefaults: defaults, debounceInterval: 0),
            recentFilesStore: TestInMemoryRecentFilesStore()
        )
    }

    private func setReadingState(
        _ position: ReadingPosition,
        scale: CGFloat,
        sessionID: UUID,
        in store: DocumentStore
    ) {
        store.setScaleMode(.manual, scaleFactor: scale, for: sessionID)
        store.updateReadingPosition(position, scaleFactor: scale, for: sessionID)
    }

    private func makeFourPaneLayout(
        in store: DocumentStore,
        windowID: UUID
    ) throws -> (rightTop: ReaderPane, rightBottom: ReaderPane, leftBottom: ReaderPane) {
        let rightTop = try XCTUnwrap(store.splitPane(from: .primary, layout: .sideBySide, in: windowID))
        let rightBottom = try XCTUnwrap(store.splitPane(from: rightTop, layout: .stacked, in: windowID))
        let leftBottom = try XCTUnwrap(store.splitPane(from: .primary, layout: .stacked, in: windowID))
        return (rightTop, rightBottom, leftBottom)
    }
}
