import AppKit

@MainActor extension NSMenuItem {
    // Context items already use representedObject for the object clicked, and tag for the color or tool.
    private static var commandKey: UInt8 = 0

    @discardableResult
    func bind(_ command: ShortcutCommand) -> Self {
        objc_setAssociatedObject(self, &Self.commandKey, command, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return self
    }

    var boundCommand: ShortcutCommand? {
        objc_getAssociatedObject(self, &Self.commandKey) as? ShortcutCommand
    }
}

extension AppConfiguration {
    /// Reorder only actions offered by the source view, retaining permission checks and click targets.
    @MainActor func arrange(_ menu: NSMenu, for surface: CommandSurface) {
        var entries: [ShortcutCommand: (item: NSMenuItem, group: Int)] = [:]
        var group = 0
        for item in menu.items {
            if item.isSeparatorItem { group += 1; continue }
            guard let command = item.boundCommand else { assertionFailure("Unbound menu item"); continue }
            if item.submenu?.items.isEmpty == true { continue }
            if let binding = shortcuts.bindings[command] {
                item.keyEquivalent = binding.menuKeyEquivalent
                item.keyEquivalentModifierMask = binding.modifierMask
            }
            entries[command] = (item, group)
        }
        var previousGroup: Int?
        var items: [NSMenuItem] = []
        for command in commandLayout.visible(surface) {
            guard let entry = entries[command] else { continue }
            if let previousGroup, previousGroup != entry.group { items.append(.separator()) }
            items.append(entry.item)
            previousGroup = entry.group
        }
        menu.items = items
    }
}
