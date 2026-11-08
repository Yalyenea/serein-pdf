import Foundation
import os

struct PersistedDocumentStoreState: Codable, Equatable, Sendable {
    struct SessionReference: Codable, Equatable, Sendable {
        var id: UUID
        var url: URL
        var title: String?
        var documentSourceID: UUID?
        var tabSessionID: UUID?
        var readingState: PersistedReadingState?
        var needsInitialReadingPosition: Bool

        init(id: UUID = UUID(), url: URL, title: String? = nil,
             documentSourceID: UUID? = nil, tabSessionID: UUID? = nil, readingState: PersistedReadingState? = nil,
             needsInitialReadingPosition: Bool = false) {
            self.id = id
            self.url = url
            self.title = title
            self.documentSourceID = documentSourceID
            self.tabSessionID = tabSessionID
            self.readingState = readingState
            self.needsInitialReadingPosition = needsInitialReadingPosition
        }
    }

    var sessions: [SessionReference]
    var workspaceWindows: [WindowWorkspace]

    init(sessions: [SessionReference], workspaceWindows: [WindowWorkspace]) {
        self.sessions = sessions
        self.workspaceWindows = workspaceWindows
    }

    private enum CodingKeys: String, CodingKey {
        case sessions
        case schemaVersion
        case workspaceWindows
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Int.self, forKey: .schemaVersion) == 2 else {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: container, debugDescription: "Unsupported workspace schema version")
        }
        let sessions = try container.decode([SessionReference].self, forKey: .sessions)
        let windows = try container.decode([WindowWorkspace].self, forKey: .workspaceWindows)
        guard windows.allSatisfy({ window in
            !window.workspaces.isEmpty && window.workspaces.contains { $0.id == window.activeWorkspaceID }
        }) else {
            throw DecodingError.dataCorruptedError(forKey: .workspaceWindows, in: container, debugDescription: "Invalid active workspace")
        }
        self.init(sessions: sessions, workspaceWindows: windows)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(2, forKey: .schemaVersion)
        try container.encode(sessions, forKey: .sessions)
        try container.encode(workspaceWindows, forKey: .workspaceWindows)
    }
}

protocol DocumentStorePersistence {
    func loadState() throws -> PersistedDocumentStoreState?
    func saveState(_ state: PersistedDocumentStoreState) throws
    func flush() throws
}

final class UserDefaultsDocumentStorePersistence: DocumentStorePersistence, @unchecked Sendable {
    static let stateKey = "Serein.DocumentStoreState"
    static let debounceInterval: TimeInterval = 0.25

    private static let logger = Logger(subsystem: "local.yfff.Serein", category: "DocumentStorePersistence")

    private let userDefaults: UserDefaults
    private let debounceInterval: TimeInterval
    private let lock = NSLock()
    private let persistenceQueue = DispatchQueue(
        label: "local.yfff.Serein.DocumentStorePersistence",
        qos: .utility
    )
    private let persistenceQueueKey = DispatchSpecificKey<UInt8>()
    private var lastPersistedState: PersistedDocumentStoreState?
    private var pendingState: PersistedDocumentStoreState?
    private var mutationGeneration: UInt64 = 0
    private var scheduleGeneration: UInt64 = 0
    private var flushWorkItem: DispatchWorkItem?

    init(
        userDefaults: UserDefaults = .standard,
        debounceInterval: TimeInterval = UserDefaultsDocumentStorePersistence.debounceInterval
    ) {
        self.userDefaults = userDefaults
        self.debounceInterval = max(0, debounceInterval)
        persistenceQueue.setSpecific(key: persistenceQueueKey, value: 1)
    }

    deinit {
        lock.lock()
        flushWorkItem?.cancel()
        lock.unlock()
        try? flush()
    }

    func loadState() throws -> PersistedDocumentStoreState? {
        if DispatchQueue.getSpecific(key: persistenceQueueKey) != nil {
            return try loadPersistedState()
        }
        return try persistenceQueue.sync { try loadPersistedState() }
    }

    private func loadPersistedState() throws -> PersistedDocumentStoreState? {
        try flush()
        guard let data = userDefaults.data(forKey: Self.stateKey) else { return nil }
        let state = try JSONDecoder().decode(PersistedDocumentStoreState.self, from: data)
        lock.lock()
        lastPersistedState = state
        lock.unlock()
        return state
    }

    func saveState(_ state: PersistedDocumentStoreState) throws {
        lock.lock()
        guard pendingState != state,
              pendingState != nil || lastPersistedState != state else {
            lock.unlock()
            return
        }
        pendingState = state
        mutationGeneration &+= 1
        let flushImmediately = debounceInterval <= 0
        scheduleFlushLocked()
        lock.unlock()
        if flushImmediately {
            try flush()
        }
    }

    func flush() throws {
        if DispatchQueue.getSpecific(key: persistenceQueueKey) != nil {
            try persistPendingState()
        } else {
            try persistenceQueue.sync { try persistPendingState() }
        }
    }

    private func persistPendingState() throws {
        // Snapshot and write share one queue; concurrent flushes preserve order.
        lock.lock()
        flushWorkItem?.cancel()
        flushWorkItem = nil
        scheduleGeneration &+= 1
        guard let snapshot = persistenceSnapshotLocked() else {
            lock.unlock()
            return
        }
        lock.unlock()

        try Self.write(snapshot.state, to: userDefaults)
        markPersisted(snapshot)
    }

    private func scheduleFlushLocked() {
        flushWorkItem?.cancel()
        guard debounceInterval > 0 else { return }
        scheduleGeneration &+= 1
        let scheduledGeneration = scheduleGeneration
        let workItem = DispatchWorkItem { [weak self] in
            self?.persistScheduled(generation: scheduledGeneration)
        }
        flushWorkItem = workItem
        persistenceQueue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private func persistScheduled(generation scheduledGeneration: UInt64) {
        lock.lock()
        guard scheduleGeneration == scheduledGeneration,
              let snapshot = persistenceSnapshotLocked() else {
            lock.unlock()
            return
        }
        lock.unlock()

        do {
            try Self.write(snapshot.state, to: userDefaults)
            markPersisted(snapshot)
        } catch {
            Self.logger.error("Failed to persist document store: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func persistenceSnapshotLocked() -> PersistenceSnapshot? {
        pendingState.map {
            PersistenceSnapshot(state: $0, generation: mutationGeneration)
        }
    }

    private func markPersisted(_ snapshot: PersistenceSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        lastPersistedState = snapshot.state
        if mutationGeneration == snapshot.generation,
           pendingState == snapshot.state {
            pendingState = nil
            flushWorkItem = nil
        }
    }

    private static func write(_ state: PersistedDocumentStoreState, to userDefaults: UserDefaults) throws {
        let data = try JSONEncoder().encode(state)
        userDefaults.set(data, forKey: Self.stateKey)
    }

    private struct PersistenceSnapshot: Sendable {
        let state: PersistedDocumentStoreState
        let generation: UInt64
    }
}
