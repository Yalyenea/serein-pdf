import AppKit

@MainActor
final class TabWindowMoveMenu: NSObject {
    private struct WindowMoveDestination {
        let sessionID: UUID
        let windowID: UUID
    }
    var onWindowActivationRequested: ((UUID) -> Void)?
    private let documentStore: DocumentStore
    private let windowID: UUID
    private weak var owner: NSViewController?

    init(owner: NSViewController, documentStore: DocumentStore, windowID: UUID) {
        self.owner = owner
        self.documentStore = documentStore
        self.windowID = windowID
    }

    private func flushPendingReadingPositions() {
        (owner?.view.window?.windowController as? MainWindowController)?.flushPendingReadingPositions()
    }

    func moveWindowMenu(for sessionID: UUID) -> NSMenu? {
        guard canMoveSession(sessionID) else { return nil }
        let windowIDs = documentStore.windowIDs()
        let destinations = windowIDs.filter { $0 != windowID }
        let menu = NSMenu()
        for destinationID in destinations {
            let number = (windowIDs.firstIndex(of: destinationID) ?? 0) + 1
            let title = documentStore.activeSession(in: destinationID)
                .flatMap { $0.isBlank ? nil : $0.title } ?? L10n.text("Empty Window", "空窗口")
            let item = NSMenuItem(title: L10n.text("Window \(number): \(title)", "窗口 \(number)：\(title)"),
                                  action: #selector(moveDocumentToWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = WindowMoveDestination(sessionID: sessionID, windowID: destinationID)
            menu.addItem(item)
        }
        if !destinations.isEmpty { menu.addItem(.separator()) }
        let newItem = NSMenuItem(title: L10n.text("New window", "新建窗口"),
                                 action: #selector(moveDocumentToNewWindow(_:)), keyEquivalent: "")
        newItem.target = self
        newItem.representedObject = sessionID
        menu.addItem(newItem)
        return menu
    }

    @objc private func moveDocumentToWindow(_ sender: NSMenuItem) {
        guard let destination = sender.representedObject as? WindowMoveDestination,
              canMoveSession(destination.sessionID),
              documentStore.windowIDs().contains(destination.windowID) else { return }
        flushPendingReadingPositions()
        guard documentStore.moveSession(destination.sessionID, from: windowID, to: destination.windowID) else { return }
        onWindowActivationRequested?(destination.windowID)
    }

    @objc private func moveDocumentToNewWindow(_ sender: NSMenuItem) {
        guard let sessionID = sender.representedObject as? UUID,
              canMoveSession(sessionID) else { return }
        flushPendingReadingPositions()
        // Use the existing atomic operation so a failed move cannot leave an empty window.
        documentStore.activateTab(sessionID: sessionID, in: windowID)
        guard let destinationID = documentStore.moveActiveSessionToNewWindow(from: windowID) else { return }
        onWindowActivationRequested?(destinationID)
    }

    private func canMoveSession(_ sessionID: UUID) -> Bool {
        documentStore.windowIDs().contains(windowID)
            && documentStore.sessions(in: windowID).contains { $0.id == sessionID && !$0.isBlank }
    }
}
