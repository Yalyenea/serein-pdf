import AppKit
import IOKit

final class ReaderShortcutWindow: NSWindow {
    var onShortcutSequence: ((ShortcutCommand) -> Void)?
    private var prefixTimestamp: TimeInterval?

    override func resignKey() {
        prefixTimestamp = nil
        super.resignKey()
    }

    private func handleSequence(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let onShortcutSequence else { return false }
        if ShortcutCommand.chordPrefix.matches(event: event) {
            prefixTimestamp = event.timestamp
            return true
        }
        guard let start = prefixTimestamp else { return false }
        prefixTimestamp = nil
        guard event.timestamp - start < 2 else { return false }
        if let command = ShortcutCommand.commandAfterPrefix(event) {
            onShortcutSequence(command)
            return true
        }
        return event.keyCode == 53
    }

    var plainShortcutHandler: ((NSEvent, NSWindow) -> Bool)?
    var blankPageKeyHandler: ((NSEvent) -> Bool)?
    var presentationShortcutHandler: ((NSEvent) -> Bool)?
    var overviewKeyHandler: ((NSEvent) -> Bool)?
    var pdfEditingKeyHandler: ((NSEvent) -> Bool)?
    var numberedTabShortcutHandler: ((Int) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { prefixTimestamp = nil }
        if handleSequence(event) { return }
        if handleAreaSelectionKey(event) { return }
        if event.type == .keyDown, pdfEditingKeyHandler?(event) == true { return }
        if (event.type == .keyDown || event.type == .keyUp), overviewKeyHandler?(event) == true { return }
        if event.type == .keyDown,
           presentationShortcutHandler?(event) == true {
            return
        }
        if shouldHandleTransparentTitlebarDrag(with: event) {
            performDrag(with: event)
            return
        }

        if handlePhysicalCommandNumberShortcut(with: event) {
            return
        }

        if event.type == .keyDown,
           blankPageKeyHandler?(event) == true {
            return
        }

        if event.type == .keyDown,
           plainShortcutHandler?(event, self) == true {
            return
        }

        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleSequence(event) { return true }
        if handleAreaSelectionKey(event) { return true }
        if pdfEditingKeyHandler?(event) == true { return true }
        if overviewKeyHandler?(event) == true { return true }
        if presentationShortcutHandler?(event) == true {
            return true
        }
        if handlePhysicalCommandNumberShortcut(with: event) {
            return true
        }

        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers.isEmpty == false, plainShortcutHandler?(event, self) == true {
            return true
        }
        if event.type == .keyDown,
           modifiers.contains(.command) == false,
           let firstResponder,
           ReaderShortcutsController.shouldHandlePlainShortcut(for: firstResponder) == false {
            // Deliver typing and native Control bindings before a cached menu
            // equivalent can turn them into reader commands.
            firstResponder.keyDown(with: event)
            return true
        }
        if modifiers.isEmpty { return false }
        return super.performKeyEquivalent(with: event)
    }

    private func handleAreaSelectionKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.modifierFlags.contains(.command),
              let selection = firstResponder as? ReaderAreaSelectionView else { return false }
        selection.keyDown(with: event)
        return true
    }

    func handlePhysicalCommandNumberShortcut(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              let characters = event.charactersIgnoringModifiers,
              characters.count == 1,
              let number = Int(characters),
              KeyboardShortcut.sidedCommandNumbers.contains(number) else { return false }

        let rawModifiers = event.modifierFlags.rawValue
        let usesLeftCommand = rawModifiers & UInt(NX_DEVICELCMDKEYMASK) != 0
        let usesRightCommand = rawModifiers & UInt(NX_DEVICERCMDKEYMASK) != 0

        switch (usesLeftCommand, usesRightCommand) {
        case (true, false):
            if number <= 3 {
                numberedTabShortcutHandler?(number)
            }
            return true
        case (false, true):
            return false
        case (false, false), (true, true):
            return true
        }
    }

    func shouldHandleTransparentTitlebarDrag(with event: NSEvent) -> Bool {
        guard event.type == .leftMouseDown,
              event.clickCount == 1,
              toolbar == nil,
              // Native titlebar accessories handle their own controls and background dragging.
              titlebarAccessoryViewControllers.allSatisfy({ $0.view.isHiddenOrHasHiddenAncestor }),
              styleMask.contains(.fullSizeContentView),
              styleMask.contains(.fullScreen) == false,
              isMovable else {
            return false
        }
        guard let contentView else { return false }

        let location = event.locationInWindow
        guard contentView.bounds.contains(location),
              locationIntersectsStandardWindowButton(location) == false else {
            return false
        }

        let dragBoundaryY = min(max(contentLayoutRect.maxY, contentView.bounds.minY), contentView.bounds.maxY)
        return location.y >= dragBoundaryY
    }

    private func locationIntersectsStandardWindowButton(_ location: NSPoint) -> Bool {
        let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        return buttonTypes.contains { type in
            guard let button = standardWindowButton(type), button.isHidden == false else { return false }
            let buttonFrame = button.convert(button.bounds, to: nil).insetBy(dx: -4, dy: -4)
            return buttonFrame.contains(location)
        }
    }
}
