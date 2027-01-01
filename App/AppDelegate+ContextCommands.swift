import AppKit

extension ShortcutCommand {
    enum ContextTarget {
        case reader, tools, window
    }

    var contextTarget: ContextTarget? {
        switch self {
        case .copySelection, .copySnippet, .copyArea, .copyImage, .openLink, .copyLink, .chooseHighlightColor:
            .reader
        case .editPDFText, .pdfStyle, .deletePDFObject, .finishPDFEditing, .rotatePagesLeft, .rotatePagesRight,
             .insertBlankPage, .insertPDFPages, .extractPages, .deletePages, .finishOrganizing:
            .tools
        case .moveToWindow, .openWith, .startContinuousReading, .exitContinuousReading, .moveTabsToOtherSide,
             .moveNavigatorToOtherSide, .showOutline, .showPages, .showSearch, .showAnnotations, .equalizeSplit, .closePane:
            .window
        default: nil
        }
    }
}

extension AppDelegate {
    func canPerformContextCommand(_ command: ShortcutCommand) -> Bool {
        guard let controller = mainWindowController, let window = controller.window, window.attachedSheet == nil else { return false }
        let split = controller.splitViewController
        switch command.contextTarget {
        case .reader:
            let annotations = split.rightSidebarViewController.annotationsViewController
            if annotations.hasContextFocus { return annotations.canPerformContextCommand(command) }
            return split.readerViewController.canPerformContextCommand(command, at: window.mouseLocationOutsideOfEventStream)
        case .tools: return split.readerViewController.canPerformPDFCommand(command)
        case .window: return controller.canPerformWindowCommand(command)
        case nil: return false
        }
    }

    func performContextCommand(_ command: ShortcutCommand, at point: NSPoint? = nil) {
        guard let controller = mainWindowController, let window = controller.window, window.attachedSheet == nil else { return }
        let split = controller.splitViewController
        switch command.contextTarget {
        case .reader:
            let annotations = split.rightSidebarViewController.annotationsViewController
            if annotations.hasContextFocus {
                annotations.performContextCommand(command)
            } else {
                split.readerViewController.performContextCommand(command, at: point ?? window.mouseLocationOutsideOfEventStream)
            }
        case .tools: split.readerViewController.performPDFCommand(command)
        case .window: controller.performWindowCommand(command)
        case nil: break
        }
    }

    func performAnnotationCommand(_ command: ShortcutCommand, at point: NSPoint? = nil) {
        guard let controller = mainWindowController else { return }
        let split = controller.splitViewController
        let annotations = split.rightSidebarViewController.annotationsViewController
        if annotations.hasContextFocus {
            annotations.performContextCommand(command)
        } else if command == .addComment {
            split.readerViewController.annotationInteraction.addOrEditComment(at: point)
        } else if command == .removeHighlight {
            split.readerViewController.annotationInteraction.removeHighlightUnderCursor(at: point)
        } else if let index = ShortcutCommand.highlightColors.firstIndex(of: command) {
            let reader = split.readerViewController
            if !controller.isAnnotationModeEnabled, let location = point ?? controller.window?.mouseLocationOutsideOfEventStream,
               reader.canPerformContextCommand(command, at: location) {
                reader.performContextCommand(command, at: location)
            } else {
                documentStore.selectHighlightColor(at: index)
            }
        }
    }

    @objc func performToolAction(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? ShortcutCommand else { return }
        shortcutHandlerMap()[command]?()
    }

    func configureToolbar(_ command: ShortcutCommand) {
        var configuration = appConfiguration
        configuration.layout.pdfToolbar.apply(command)
        if configuration != appConfiguration { applyUpdatedConfiguration(configuration) }
    }
}
