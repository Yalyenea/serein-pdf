import Foundation

/// Snapshot of tab-list UI inputs. Skip rebuild when equal across store notifications.
struct TabsFingerprint: Equatable {
    struct Item: Equatable {
        var id: UUID
        var title: String
        var isDirty: Bool
    }

    var paneNumbers: [UUID: [Int]]
    var focusedNumber: Int?
    var activeSessionID: UUID?
    var selectedSessionIDs: Set<UUID>
    var continuousSessionIDs: [UUID]
    var items: [Item]

    @MainActor
    static func capture(
        from store: DocumentStore,
        windowID: UUID
    ) -> TabsFingerprint {
        let sessions = store.sessions(in: windowID)
        let panes = store.readerPanes(in: windowID)
        var numbers: [UUID: [Int]] = [:]
        var focusedNumber: Int?
        if panes.count > 1 {
            let focus = store.focusedPane(in: windowID)
            for (index, pane) in panes.enumerated() {
                guard let sessionID = pane.sessionID,
                      let tabID = store.publicSessionID(forDisplayedSessionID: sessionID, in: windowID) else { continue }
                numbers[tabID, default: []].append(index + 1)
                if pane.id == focus { focusedNumber = index + 1 }
            }
        }
        return TabsFingerprint(
            paneNumbers: numbers, focusedNumber: focusedNumber,
            activeSessionID: store.activeSessionID(in: windowID).flatMap {
                store.publicSessionID(forDisplayedSessionID: $0, in: windowID)
            },
            selectedSessionIDs: store.selectedSessionIDs(in: windowID),
            continuousSessionIDs: store.continuousReadingSessionIDs(in: windowID),
            items: sessions.map { Item(id: $0.id, title: $0.title, isDirty: $0.isDirty) }
        )
    }
}
