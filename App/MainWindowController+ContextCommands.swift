import AppKit

extension RightSidebarMode {
    var showCommand: ShortcutCommand {
        switch self {
        case .outline: .showOutline
        case .pages: .showPages
        case .search: .showSearch
        case .annotations: .showAnnotations
        }
    }
}

extension MainWindowController {
    func canPerformWindowCommand(_ command: ShortcutCommand) -> Bool {
        guard let session = documentStore.activeSession(in: windowID) else { return false }
        switch command {
        case .moveToWindow, .openWith:
            return !session.isBlank
        case .startContinuousReading:
            return documentStore.canStartContinuousReadingFromSelection(in: windowID)
        case .exitContinuousReading:
            return documentStore.isContinuousReadingEnabled(in: windowID)
        case .moveTabsToOtherSide:
            return !isDemoModeEnabled && documentStore.tabPresentationMode(in: windowID) == .verticalSidebar
        case .moveNavigatorToOtherSide:
            return !isDemoModeEnabled
        case .showOutline, .showPages, .showSearch, .showAnnotations:
            guard !session.isBlank, !isDemoModeEnabled, !isAllPagesOverviewActive,
                  let mode = RightSidebarMode.allCases.first(where: { $0.showCommand == command }) else { return false }
            return mode.supports(session)
        case .equalizeSplit, .closePane:
            return isReaderSplitEnabled && documentStore.zoomedPane(in: windowID) == nil
        default:
            return false
        }
    }

    func performWindowCommand(_ command: ShortcutCommand) {
        guard canPerformWindowCommand(command) else { return }
        switch command {
        case .moveToWindow, .openWith:
            guard let current = documentStore.activeSessionID(in: windowID),
                  let tab = documentStore.publicSessionID(forDisplayedSessionID: current, in: windowID) else { return }
            let coordinator = documentStore.tabPresentationMode(in: windowID) == .verticalSidebar
                ? splitViewController.verticalTabsViewController.coordinator
                : splitViewController.titlebarTabsController.coordinator
            let view = splitViewController.readerViewController.view
            coordinator.destinationMenu(command, for: tab)?.popUp(
                positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view
            )
        case .startContinuousReading:
            documentStore.startContinuousReadingFromSelectedSessions(in: windowID)
        case .exitContinuousReading:
            documentStore.stopContinuousReading(in: windowID)
        case .moveTabsToOtherSide, .moveNavigatorToOtherSide:
            let arrangement = SidebarArrangement(store: documentStore, windowID: windowID)
            if command == .moveTabsToOtherSide, arrangement.stacked {
                documentStore.setStacksSidebars(false, in: windowID)
            } else {
                documentStore.setNavigatorPosition(arrangement.navigator.opposite, in: windowID)
            }
        case .equalizeSplit:
            splitViewController.readerWorkspaceViewController.equalizeSplitRatios()
        case .closePane:
            splitViewController.readerWorkspaceViewController.closeFocusedPane()
        default:
            guard let mode = RightSidebarMode.allCases.first(where: { $0.showCommand == command }) else { return }
            if mode == .search { showFindBar() }
            splitViewController.rightSidebarViewController.setMode(mode)
            documentStore.setRightSidebarVisible(true, in: windowID)
        }
    }
}
