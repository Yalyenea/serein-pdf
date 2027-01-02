import Foundation
import XCTest
@testable import Serein

final class ReadingStateStoreTests: XCTestCase {
    func testLegacyPDFLocationKeepsItsOriginalEncodingAlongsideEPUB() throws {
        let oldRecord = Data("""
        {"url":"file:///tmp/legacy.pdf","displayMode":"single_page_continuous",
         "scaleMode":"manual","scaleFactor":1.25,
         "readingPosition":{"pageIndex":42,"pointX":18.5,"pointY":312}}
        """.utf8)
        let state = try JSONDecoder().decode(PersistedReadingState.self, from: oldRecord)
        XCTAssertEqual(state.readingPosition, .pdf(ReadingPosition(pageIndex: 42, point: CGPoint(x: 18.5, y: 312))))
        let encodedLocation = try JSONEncoder().encode(state.readingPosition)
        XCTAssertEqual(try JSONDecoder().decode(ReadingPosition.self, from: encodedLocation), state.readingPosition.pdfPosition)
        let positions = [state.readingPosition, .epub(EPUBPosition(chapter: 2, offset: 312))]
        XCTAssertEqual(try JSONDecoder().decode([ReadingLocation].self, from: JSONEncoder().encode(positions)), positions)
    }

    func testConcurrentSavesAndFlushesPreserveEveryReadingState() throws {
        let suiteName = "SereinTests.ReadingStateStore.Concurrent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsReadingStateStore(userDefaults: defaults, debounceInterval: 60)
        let states = (0..<32).map {
            makeState(url: URL(fileURLWithPath: "/tmp/concurrent-\($0).pdf"), page: $0)
        }

        DispatchQueue.concurrentPerform(iterations: states.count) { index in
            do {
                try store.saveState(states[index])
                try store.flush()
            } catch {
                XCTFail("Concurrent persistence failed: \(error)")
            }
        }
        try store.flush()

        let data = try XCTUnwrap(defaults.data(forKey: UserDefaultsReadingStateStore.stateKey))
        let persisted = try JSONDecoder().decode([String: PersistedReadingState].self, from: data)
        XCTAssertEqual(persisted, Dictionary(uniqueKeysWithValues: states.map { ($0.url.absoluteString, $0) }))
    }

    func testSaveAndLoadReadingStateByDocumentURL() throws {
        let suiteName = "SereinTests.ReadingStateStore.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        // Immediate write for deterministic unit tests.
        let store = UserDefaultsReadingStateStore(userDefaults: userDefaults, debounceInterval: 0)
        let url = URL(fileURLWithPath: "/tmp/test.pdf")
        let state = PersistedReadingState(
            url: url,
            displayMode: .bookContinuous,
            scaleMode: .manual,
            scaleFactor: 1.6,
            readingPosition: .pdf(ReadingPosition(pageIndex: 5, point: CGPoint(x: 18, y: 24)))
        )

        try store.saveState(state)
        let loaded = try store.loadState(for: url)

        XCTAssertEqual(loaded, state)
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testLRUEvictsOldestEntriesBeyondLimit() throws {
        let suiteName = "SereinTests.ReadingStateStore.LRU.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        let store = UserDefaultsReadingStateStore(
            userDefaults: userDefaults,
            maxEntries: 2,
            debounceInterval: 0
        )

        let first = URL(fileURLWithPath: "/tmp/first.pdf")
        let second = URL(fileURLWithPath: "/tmp/second.pdf")
        let third = URL(fileURLWithPath: "/tmp/third.pdf")

        try store.saveState(makeState(url: first, page: 0))
        try store.saveState(makeState(url: second, page: 1))
        try store.saveState(makeState(url: third, page: 2))

        XCTAssertNil(try store.loadState(for: first))
        XCTAssertEqual(try store.loadState(for: second)?.readingPosition.pdfPosition?.pageIndex, 1)
        XCTAssertEqual(try store.loadState(for: third)?.readingPosition.pdfPosition?.pageIndex, 2)

        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testLRUOrderSurvivesStoreRecreation() throws {
        let suiteName = "SereinTests.ReadingStateStore.RestartLRU.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let first = URL(fileURLWithPath: "/tmp/restart-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/restart-second.pdf")
        let third = URL(fileURLWithPath: "/tmp/restart-third.pdf")
        let firstState = makeState(url: first, page: 1)
        let secondState = makeState(url: second, page: 2)
        let thirdState = makeState(url: third, page: 3)

        do {
            let store = UserDefaultsReadingStateStore(
                userDefaults: userDefaults,
                maxEntries: 2,
                debounceInterval: 60
            )
            try store.saveState(firstState)
            try store.saveState(secondState)
            try store.flush()
        }

        do {
            let store = UserDefaultsReadingStateStore(
                userDefaults: userDefaults,
                maxEntries: 2,
                debounceInterval: 60
            )
            XCTAssertEqual(try store.loadState(for: first), firstState)
            try store.flush()
        }

        do {
            let store = UserDefaultsReadingStateStore(
                userDefaults: userDefaults,
                maxEntries: 2,
                debounceInterval: 60
            )
            try store.saveState(thirdState)
            try store.flush()
        }

        let verifier = UserDefaultsReadingStateStore(
            userDefaults: userDefaults,
            maxEntries: 2,
            debounceInterval: 60
        )
        XCTAssertNil(try verifier.loadState(for: second))
        XCTAssertEqual(try verifier.loadState(for: first), firstState)
        XCTAssertEqual(try verifier.loadState(for: third), thirdState)
    }

    func testDictionaryOnlyStateMigratesLRUWithoutLosingReadingProgress() throws {
        let suiteName = "SereinTests.ReadingStateStore.LegacyMigration.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let first = URL(fileURLWithPath: "/tmp/migration-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/migration-second.pdf")
        let legacyStates = [
            first.absoluteString: makeState(url: first, page: 4),
            second.absoluteString: makeState(url: second, page: 8),
        ]
        userDefaults.set(
            try JSONEncoder().encode(legacyStates),
            forKey: UserDefaultsReadingStateStore.stateKey
        )

        let store = UserDefaultsReadingStateStore(userDefaults: userDefaults, debounceInterval: 0)

        XCTAssertEqual(try store.loadState(for: first)?.readingPosition.pdfPosition?.pageIndex, 4)
        XCTAssertEqual(try store.loadState(for: second)?.readingPosition.pdfPosition?.pageIndex, 8)
        let migratedStates = try JSONDecoder().decode(
            [String: PersistedReadingState].self,
            from: try XCTUnwrap(userDefaults.data(forKey: UserDefaultsReadingStateStore.stateKey))
        )
        let migratedOrder = try JSONDecoder().decode(
            [String].self,
            from: try XCTUnwrap(userDefaults.data(forKey: UserDefaultsReadingStateStore.lruKey))
        )
        XCTAssertEqual(migratedStates, legacyStates)
        XCTAssertEqual(Set(migratedOrder), Set(legacyStates.keys))
    }

    func testDebouncedWriteFlushesOnDemand() throws {
        let suiteName = "SereinTests.ReadingStateStore.Flush.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        let store = UserDefaultsReadingStateStore(
            userDefaults: userDefaults,
            debounceInterval: 60
        )
        let url = URL(fileURLWithPath: "/tmp/flush.pdf")
        let expectedState = PersistedReadingState(
            url: url,
            displayMode: .twoUpContinuous,
            scaleMode: .fitWidth,
            scaleFactor: 1.65,
            readingPosition: .pdf(ReadingPosition(pageIndex: 3, point: CGPoint(x: 21, y: 34)))
        )
        try store.saveState(expectedState)

        // In-memory load works before disk flush.
        XCTAssertEqual(try store.loadState(for: url), expectedState)
        XCTAssertNil(userDefaults.data(forKey: UserDefaultsReadingStateStore.stateKey))

        try store.flush()

        let peer = UserDefaultsReadingStateStore(userDefaults: userDefaults, debounceInterval: 0)
        XCTAssertEqual(try peer.loadState(for: url), expectedState)

        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testRapidSavesFlushOnlyLatestReadingState() throws {
        let suiteName = "SereinTests.ReadingStateStore.Coalescing.\(UUID().uuidString)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsReadingStateStore(
            userDefaults: userDefaults,
            debounceInterval: 60
        )
        let url = URL(fileURLWithPath: "/tmp/coalesced.pdf")

        try store.saveState(makeState(url: url, page: 1))
        try store.saveState(makeState(url: url, page: 2))
        try store.saveState(makeState(url: url, page: 3))
        XCTAssertNil(userDefaults.data(forKey: UserDefaultsReadingStateStore.stateKey))

        try store.flush()

        let peer = UserDefaultsReadingStateStore(userDefaults: userDefaults, debounceInterval: 0)
        XCTAssertEqual(try peer.loadState(for: url)?.readingPosition.pdfPosition?.pageIndex, 3)
    }

    private func makeState(url: URL, page: Int) -> PersistedReadingState {
        PersistedReadingState(
            url: url,
            displayMode: .singlePageContinuous,
            scaleMode: .manual,
            scaleFactor: 1.0,
            readingPosition: .pdf(ReadingPosition(pageIndex: page, point: .zero))
        )
    }
}
