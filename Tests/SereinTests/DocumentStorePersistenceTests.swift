import Foundation
import XCTest
@testable import Serein

final class DocumentStorePersistenceTests: XCTestCase {
    func testEmptyOutlineVisibilityChoiceRoundTripsAndOldWindowsDecodeWithoutIt() throws {
        var window = WindowWorkspace()
        window.outlineVisibilityWhileEmpty = true
        let encoded = try JSONEncoder().encode(window)
        XCTAssertEqual(try JSONDecoder().decode(WindowWorkspace.self, from: encoded), window)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "outlineVisibilityWhileEmpty")
        let priorFormat = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(WindowWorkspace.self, from: priorFormat)
        XCTAssertNil(decoded.outlineVisibilityWhileEmpty)
        XCTAssertEqual(decoded.workspaces, window.workspaces)
        XCTAssertEqual(decoded.isRightSidebarVisible, window.isRightSidebarVisible)
    }

    func testEmptyStateRoundTrips() throws {
        let state = PersistedDocumentStoreState(sessions: [], workspaceWindows: [])
        let decoded = try JSONDecoder().decode(
            PersistedDocumentStoreState.self,
            from: JSONEncoder().encode(state)
        )
        XCTAssertEqual(decoded, state)
    }

    func testStateJSONWithoutSchemaVersionThrows() {
        let json = #"{"sessions": [], "workspaceWindows": []}"#
        XCTAssertThrowsError(try JSONDecoder().decode(
            PersistedDocumentStoreState.self,
            from: Data(json.utf8)
        ))
    }

    func testPendingStateFlushesOnDeinitialization() throws {
        let suiteName = "SereinTests.DocumentStorePersistence.Deinit.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let state = PersistedDocumentStoreState(sessions: [], workspaceWindows: [])
        do {
            let persistence = UserDefaultsDocumentStorePersistence(userDefaults: defaults, debounceInterval: 60)
            try persistence.saveState(state)
        }
        let data = try XCTUnwrap(defaults.data(forKey: UserDefaultsDocumentStorePersistence.stateKey))
        XCTAssertEqual(try JSONDecoder().decode(PersistedDocumentStoreState.self, from: data), state)
    }

    func testDebouncedSavesCoalesceAndFlushLatestState() throws {
        let suiteName = "SereinTests.DocumentStorePersistence.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let persistence = UserDefaultsDocumentStorePersistence(
            userDefaults: userDefaults,
            debounceInterval: 60
        )
        let firstURL = URL(fileURLWithPath: "/tmp/first.pdf")
        let first = PersistedDocumentStoreState(
            sessions: [.init(url: firstURL)],
            workspaceWindows: [WindowWorkspace()]
        )
        let secondURL = URL(fileURLWithPath: "/tmp/second.pdf")
        let second = PersistedDocumentStoreState(
            sessions: [.init(url: secondURL)],
            workspaceWindows: [WindowWorkspace()]
        )

        try persistence.saveState(first)
        try persistence.saveState(second)
        XCTAssertNil(userDefaults.data(forKey: UserDefaultsDocumentStorePersistence.stateKey))

        try persistence.flush()

        let stored = try JSONDecoder().decode(
            PersistedDocumentStoreState.self,
            from: try XCTUnwrap(userDefaults.data(forKey: UserDefaultsDocumentStorePersistence.stateKey))
        )
        XCTAssertEqual(stored, second)
    }

    func testLoadTracksPersistedStateSoUnchangedSaveDoesNotBecomePending() throws {
        let suiteName = "SereinTests.DocumentStorePersistence.Unchanged.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let state = PersistedDocumentStoreState(
            sessions: [],
            workspaceWindows: []
        )
        userDefaults.set(
            try JSONEncoder().encode(state),
            forKey: UserDefaultsDocumentStorePersistence.stateKey
        )
        let persistence = UserDefaultsDocumentStorePersistence(
            userDefaults: userDefaults,
            debounceInterval: 60
        )

        let loadedState = try XCTUnwrap(persistence.loadState())
        XCTAssertEqual(loadedState, state)
        try persistence.saveState(loadedState)
        userDefaults.removeObject(forKey: UserDefaultsDocumentStorePersistence.stateKey)
        try persistence.flush()

        XCTAssertNil(userDefaults.data(forKey: UserDefaultsDocumentStorePersistence.stateKey))
    }
}
