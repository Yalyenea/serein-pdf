import AppKit

/// Shared cross-window tab drop validation used by both sidebar and titlebar tab containers.
@MainActor
enum TabDropSupport {
    static func acceptedPayload(from sender: NSDraggingInfo, destinationWindowID: UUID?) -> TabDragPayload? {
        guard let destinationWindowID,
              let payload = TabDragPayload.read(from: sender.draggingPasteboard),
              payload.sourceWindowID != destinationWindowID else { return nil }
        return payload
    }

    static func dragOperation(for sender: NSDraggingInfo, destinationWindowID: UUID?) -> NSDragOperation {
        acceptedPayload(from: sender, destinationWindowID: destinationWindowID) == nil ? [] : .move
    }

    static func performDrop(
        from sender: NSDraggingInfo,
        destinationWindowID: UUID?,
        onMoveTab: ((TabDragPayload) -> Bool)?
    ) -> Bool {
        guard let payload = acceptedPayload(from: sender, destinationWindowID: destinationWindowID) else {
            return false
        }
        return onMoveTab?(payload) == true
    }
}

/// Shared tab list construction, selection, drag-drop, and rename helpers shared by
/// `VerticalTabsViewController` and `TitlebarTabsController`.
@MainActor
final class TabListCoordinator {
    let documentStore: DocumentStore
    let windowID: UUID
    private weak var ownerViewController: NSViewController?
    private lazy var windowMenu: TabWindowMoveMenu = {
        guard let ownerViewController else {
            fatalError("TabListCoordinator accessed windowMenu after owner deallocation")
        }
        return TabWindowMoveMenu(owner: ownerViewController, documentStore: documentStore, windowID: windowID)
    }()

    var onCloseSessionRequested: ((UUID) -> Void)?
    var onChooseSplitDocument: ((UUID) -> Bool)?
    var onAlternateSessionActivationRequested: ((UUID) -> Void)?
    var onRevealInFinderRequested: ((UUID) -> Void)?
    var onOpenWithMenuRequested: ((UUID) -> NSMenu?)?
    var onWindowActivationRequested: ((UUID) -> Void)? {
        get { windowMenu.onWindowActivationRequested }
        set { windowMenu.onWindowActivationRequested = newValue }
    }

    init(owner: NSViewController, documentStore: DocumentStore, windowID: UUID) {
        self.ownerViewController = owner
        self.documentStore = documentStore
        self.windowID = windowID
    }

    func destinationMenu(_ command: ShortcutCommand, for sessionID: UUID) -> NSMenu? {
        switch command {
        case .moveToWindow: windowMenu.moveWindowMenu(for: sessionID)
        case .openWith: onOpenWithMenuRequested?(sessionID)
        default: nil
        }
    }

    func tabItems(in stackView: NSStackView) -> [DocumentTabItemView] {
        stackView.arrangedSubviews.compactMap { $0 as? DocumentTabItemView }
    }

    func tabItemView(for sessionID: UUID, in stackView: NSStackView) -> NSView? {
        guard let tabSessionID = documentStore.publicSessionID(
            forDisplayedSessionID: sessionID, in: windowID
        ) else { return nil }
        return tabItems(in: stackView).first { $0.sessionID == tabSessionID }
    }

    func presentationItems(in stackView: NSStackView) -> [(id: String, view: NSView)] {
        tabItems(in: stackView).map { (id: "pdf:" + $0.sessionID.uuidString, view: $0 as NSView) }
    }

    func selectedTabItemView(in stackView: NSStackView) -> DocumentTabItemView? {
        tabItems(in: stackView).first { $0.isSelected }
    }

    func tabItemView(at locationInWindow: NSPoint, in stackView: NSStackView) -> DocumentTabItemView? {
        tabItems(in: stackView).first { itemView in
            itemView.bounds.contains(itemView.convert(locationInWindow, from: nil))
        }
    }

    func rebuildTabItems(
        in stackView: NSStackView,
        style: DocumentTabItemView.Style,
        fingerprint: TabsFingerprint,
        usesGlassSelection: Bool,
        configureConstraints: (DocumentTabItemView, Bool) -> Void
    ) {
        let sessions = documentStore.sessions(in: windowID)
        let editingItem = tabItems(in: stackView).first(where: \.isEditing)
        if let editingItem, !sessions.contains(where: { $0.id == editingItem.sessionID }) {
            editingItem.finishEditing()
        }
        stackView.arrangedSubviews.forEach { subview in
            stackView.removeArrangedSubview(subview)
            if subview !== editingItem { subview.removeFromSuperview() }
        }

        let selectedSessionIDs = documentStore.selectedSessionIDs(in: windowID)
        let continuousSessionIDs = documentStore.continuousReadingSessionIDs(in: windowID)
        let continuousSessionSet = Set(continuousSessionIDs)
        let continuousLeaderID = continuousSessionIDs.first
        let activeSessionID = fingerprint.activeSessionID

        for session in sessions {
            let isReusedEditingItem = editingItem?.sessionID == session.id
            let itemView = (isReusedEditingItem ? editingItem : nil) ?? DocumentTabItemView(
                style: style,
                sessionID: session.id,
                title: session.title,
                filename: session.isBlank ? nil : session.url.lastPathComponent,
                isSelected: activeSessionID == session.id,
                isTabSelected: selectedSessionIDs.contains(session.id),
                isDirty: session.isDirty,
                isContinuousReadingMember: continuousSessionSet.contains(session.id),
                isContinuousReadingLeader: continuousLeaderID == session.id,
                canStartContinuousReading: { [weak self] in
                    guard let self else { return false }
                    return self.documentStore.canStartContinuousReadingFromSelection(in: self.windowID)
                },
                dragPayload: session.isBlank
                    ? nil
                    : TabDragPayload(sourceWindowID: windowID, sessionID: session.id),
                onSelect: { [weak self] sessionID, modifierFlags in
                    self?.handleSessionSelection(sessionID, modifierFlags: modifierFlags)
                },
                onAlternateSelect: { [weak self] sessionID in
                    self?.onAlternateSessionActivationRequested?(sessionID)
                },
                onClose: { [weak self] sessionID in
                    self?.onCloseSessionRequested?(sessionID)
                },
                onRename: { [weak self] sessionID, newTitle in
                    self?.documentStore.renameSession(newTitle, for: sessionID)
                },
                onContextMenu: { [weak self] sessionID in
                    self?.selectForContextMenuIfNeeded(sessionID)
                },
                onRevealInFinder: session.isBlank ? nil : { [weak self] sessionID in
                    self?.onRevealInFinderRequested?(sessionID)
                },
                destinationMenu: { [weak self] command, sessionID in
                    self?.destinationMenu(command, for: sessionID)
                },
                configuration: { [documentStore] in documentStore.appConfiguration },
                onStartContinuousReading: { [weak self] _ in
                    guard let self else { return }
                    _ = self.documentStore.startContinuousReadingFromSelectedSessions(in: self.windowID)
                },
                onExitContinuousReading: { [weak self] _ in
                    guard let self else { return }
                    self.documentStore.stopContinuousReading(in: self.windowID)
                },
                onMergeSelected: { [weak self] in self?.mergeSelection() }
            )
            if isReusedEditingItem {
                itemView.updateState(
                    isSelected: activeSessionID == session.id,
                    isTabSelected: selectedSessionIDs.contains(session.id),
                    isDirty: session.isDirty,
                    isContinuousReadingMember: continuousSessionSet.contains(session.id),
                    isContinuousReadingLeader: continuousLeaderID == session.id
                )
            }
            itemView.setPaneNumbers(fingerprint.paneNumbers[session.id] ?? [], focused: fingerprint.focusedNumber)
            itemView.showsSelectionMark = selectedSessionIDs.count > 1 && selectedSessionIDs.contains(session.id)
            itemView.usesGlassSelection = usesGlassSelection
            itemView.translatesAutoresizingMaskIntoConstraints = false
            stackView.addArrangedSubview(itemView)
            configureConstraints(itemView, isReusedEditingItem)
        }
        if let editingItem, !sessions.contains(where: { $0.id == editingItem.sessionID }) {
            editingItem.removeFromSuperview()
        }
    }

    func handleSessionSelection(_ sessionID: UUID, modifierFlags: NSEvent.ModifierFlags) {
        if modifierFlags.contains(.shift) {
            documentStore.selectSessionRange(through: sessionID, in: windowID, extending: modifierFlags.contains(.command))
            return
        }
        if modifierFlags.contains(.command) {
            documentStore.toggleSessionSelection(sessionID, in: windowID)
            return
        }
        if onChooseSplitDocument?(sessionID) == true { return }
        documentStore.activateTab(sessionID: sessionID, in: windowID)
    }

    func mergeSelection() {
        guard let window = ownerViewController?.view.window else { return }
        PDFMergeController.present(in: window, store: documentStore, windowID: windowID)
    }

    func selectForContextMenuIfNeeded(_ sessionID: UUID) {
        guard documentStore.selectedSessionIDs(in: windowID).contains(sessionID) == false else { return }
        documentStore.selectSessions([sessionID], in: windowID)
    }

    func handleDroppedTab(_ payload: TabDragPayload, in window: NSWindow?) -> Bool {
        guard documentStore.moveSession(
            payload.sessionID,
            from: payload.sourceWindowID,
            to: windowID
        ) else { return false }
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func handleRenameMouseEvent(
        _ event: NSEvent,
        isActive: Bool,
        containerView: NSView,
        scrollView: NSScrollView,
        stackView: NSStackView
    ) -> NSEvent? {
        guard isActive,
              !containerView.isHiddenOrHasHiddenAncestor,
              event.clickCount == 2,
              eventBelongsToWindow(event, window: containerView.window),
              containerView.bounds.contains(containerView.convert(event.locationInWindow, from: nil)),
              scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil)),
              let itemView = tabItemView(at: event.locationInWindow, in: stackView) else { return event }
        itemView.beginEditing()
        return nil
    }

    func handleRenameKeyEvent(
        _ event: NSEvent,
        isActive: Bool,
        containerView: NSView,
        stackView: NSStackView
    ) -> NSEvent? {
        guard isPlainReturnKeyEvent(event),
              isActive,
              !containerView.isHiddenOrHasHiddenAncestor,
              eventBelongsToWindow(event, window: containerView.window),
              let window = containerView.window,
              window.firstResponder is NSTextView == false,
              let selectedView = selectedTabItemView(in: stackView),
              let responder = window.firstResponder as? NSView,
              responder === selectedView || responder.isDescendant(of: selectedView) else { return event }
        selectedView.scrollToVisible(selectedView.bounds)
        selectedView.beginEditing()
        return nil
    }

    func eventBelongsToWindow(_ event: NSEvent, window: NSWindow?) -> Bool {
        guard let window else { return false }
        if let eventWindow = event.window {
            return eventWindow === window
        }
        return event.windowNumber == window.windowNumber
    }

    func isPlainReturnKeyEvent(_ event: NSEvent) -> Bool {
        guard event.characters == "\r" || event.characters == "\n" else { return false }
        return event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }

    #if DEBUG
    func testingTabDragSourceHitTargets(in stackView: NSStackView) -> [Bool] {
        tabItems(in: stackView).map { itemView in
            itemView.hitTest(NSPoint(x: itemView.frame.midX, y: itemView.frame.midY))
                is TabDragSourceButton
        }
    }
    #endif
}
