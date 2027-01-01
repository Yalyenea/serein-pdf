import AppKit

/// Only the small grip starts a drag. Tool buttons keep their normal tracking.
private final class ToolbarGrip: NSView {
    var vertical = false
    var ink = NSColor.labelColor
    var onMove: ((NSPoint, Bool) -> Void)?
    var onClick: (() -> Void)?
    private var origin: NSPoint?
    private var dragged = false

    override func draw(_ dirtyRect: NSRect) {
        ink.withAlphaComponent(0.50).setFill()
        for row in 0..<3 {
            for col in 0..<2 {
                let x = CGFloat(col) * 4 - 2
                let y = CGFloat(row - 1) * 4
                let dot = CGRect(x: bounds.midX + (vertical ? y : x) - 1,
                                 y: bounds.midY + (vertical ? x : y) - 1, width: 2, height: 2)
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        origin = event.locationInWindow
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = event.locationInWindow
        guard dragged || hypot(point.x - origin.x, point.y - origin.y) > 3 else { return }
        dragged = true
        onMove?(point, false)
    }

    override func mouseUp(with event: NSEvent) {
        origin = nil
        if dragged { onMove?(event.locationInWindow, true) } else { onClick?() }
    }

    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// Floating tools keep the same docking controls in reading, editing and page management.
final class PDFToolStrip: GlassSurfaceView {
    private struct Tool {
        let button: ReaderCardButton
        let command: ShortcutCommand
        let group: Int
        let action: (ReaderCardButton) -> Void

        var label: String {
            switch command {
            case .toggleAllPagesOverview, .finishOrganizing, .finishPDFEditing: L10n.text("Done", "完成")
            default: command.menuTitle
            }
        }
    }

    private let store: DocumentStore
    private let surface: CommandSurface
    private let grip = ToolbarGrip()
    private let more = ReaderCardButton()
    private var tools: [Tool] = []
    private var group = 0
    private var selectionLabel: NSTextField?
    private var order: [ShortcutCommand] = []
    private var controls: [NSView] = []
    private var overflow: [ReaderCardButton] = []
    private weak var pinnedButton: ReaderCardButton?
    private var dragEdge: PDFToolbarOptions.Edge?
    private var lastArea = NSRect.zero
    private var lastObstacle: NSRect?

    init(identifier: String, surface: CommandSurface, store: DocumentStore) {
        self.store = store
        self.surface = surface
        super.init(frame: .zero)
        self.identifier = .init(identifier)
        grip.identifier = .init("toolbarGrip")
        grip.toolTip = L10n.text("Drag to a side or click to set toolbar options", "拖到任一边停靠，点击调整工具栏")
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.button)
        grip.setAccessibilityLabel(grip.toolTip)
        grip.onClick = { [weak self] in
            guard let self else { return }
            self.optionsMenu()?.popUp(positioning: nil, at: .init(x: 0, y: self.grip.bounds.maxY), in: self.grip)
        }
        grip.onMove = { [weak self] point, finished in self?.drag(to: point, finished: finished) }
        addSubview(grip)
        more.identifier = .init("toolbarOverflow")
        more.toolTip = L10n.text("More Tools", "更多工具")
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: more.toolTip)
        more.imagePosition = .imageOnly
        more.target = self
        more.action = #selector(showOverflow)
        more.isHidden = true
        addSubview(more)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func optionsMenu() -> NSMenu? {
        let menu = PDFToolbarMenu(configuration: store.appConfiguration,
                                  change: { [store] in store.onPDFToolbarChange?($0) })
        return menu.items.isEmpty ? nil : menu
    }

    override func menu(for event: NSEvent) -> NSMenu? { optionsMenu() }

    func add(_ label: NSTextField) {
        selectionLabel = label
        addSubview(label)
    }

    @discardableResult
    func button(_ id: String, _ command: ShortcutCommand, pinned: Bool = false,
                action: @escaping (ReaderCardButton) -> Void) -> ReaderCardButton {
        let button = ReaderCardButton()
        button.identifier = .init(id)
        button.image = surface.icon(for: command)
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        button.tag = tools.count
        button.target = self
        button.action = #selector(clicked(_:))
        tools.append(Tool(button: button, command: command, group: group, action: action))
        if pinned { pinnedButton = button }
        addSubview(button)
        return button
    }

    func setEditingEnabled(_ enabled: Bool) {
        for tool in tools where tool.command == .editPDF || tool.command.pdfTool != nil {
            tool.button.isEnabled = enabled
        }
    }

    func divider() { group += 1 }

    private func arrange(_ commands: [ShortcutCommand]) {
        guard order != commands else { return }
        order = commands
        for view in controls where view.identifier?.rawValue == "toolDivider" { view.removeFromSuperview() }
        controls.removeAll(keepingCapacity: true)
        if let selectionLabel { controls.append(selectionLabel) }
        for tool in tools where !commands.contains(tool.command) { tool.button.isHidden = true }
        var previousGroup: Int?
        for command in commands {
            let tool = tools.first { $0.command == command }!
            if !controls.isEmpty && previousGroup != tool.group {
                let rule = NSView()
                rule.wantsLayer = true
                rule.identifier = .init("toolDivider")
                addSubview(rule)
                controls.append(rule)
            }
            controls.append(tool.button)
            previousGroup = tool.group
        }
    }

    @objc private func clicked(_ button: ReaderCardButton) {
        tools[button.tag].action(button)
    }

    @objc private func showOverflow() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for button in overflow {
            let tool = tools[button.tag]
            let item = menu.addItem(withTitle: tool.label, action: #selector(invoke(_:)), keyEquivalent: "")
            if let shortcut = store.appConfiguration.shortcuts.bindings[tool.command] {
                item.keyEquivalent = shortcut.menuKeyEquivalent
                item.keyEquivalentModifierMask = shortcut.modifierMask
            }
            item.target = self
            item.representedObject = button
            item.isEnabled = button.isEnabled
            item.image = button.image
            item.state = button.emphasized ? .on : .off
        }
        menu.popUp(positioning: nil, at: .init(x: 0, y: more.bounds.maxY), in: more)
    }

    @objc private func invoke(_ item: NSMenuItem) {
        guard let button = item.representedObject as? ReaderCardButton else { return }
        tools[button.tag].action(more)
    }

    func refresh(visible: Bool = true) {
        let configuration = store.appConfiguration
        arrange(configuration.commandLayout.visible(surface))
        isHidden = !visible || order.isEmpty
        guard !isHidden else { return }
        for tool in tools {
            let hint = configuration.shortcuts.bindings[tool.command].map { "  " + $0.displayString } ?? ""
            tool.button.toolTip = tool.label + hint
            tool.button.setAccessibilityLabel(tool.label)
        }
        applyGlass(configuration.layout.usesGlass, radius: 15)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NightModeStyle.primaryTextColor
            grip.ink = ink
            grip.needsDisplay = true
            more.contentTintColor = ink
            for child in controls {
                if let button = child as? ReaderCardButton {
                    let color = button.isEnabled ? ink : ink.withAlphaComponent(0.36)
                    SettingsChrome.applyButtonContentColor(color, to: button)
                } else if let label = child as? NSTextField {
                    label.textColor = ink
                } else if child.identifier?.rawValue == "toolDivider" {
                    child.layer?.backgroundColor = ink.withAlphaComponent(0.16).cgColor
                }
            }
        }
    }

    private func drag(to point: NSPoint, finished: Bool) {
        guard let host = superview else { return }
        let local = host.convert(point, from: nil)
        let target = Self.nearestEdge(to: local, in: host.bounds)
        dragEdge = finished ? nil : target
        if finished {
            var options = store.appConfiguration.layout.pdfToolbar
            if options.edge != target {
                options.edge = target
                store.onPDFToolbarChange?(options)
            }
        }
        dock(in: lastArea, avoiding: lastObstacle)
    }

    static func nearestEdge(to point: NSPoint, in area: NSRect) -> PDFToolbarOptions.Edge {
        let distances: [(PDFToolbarOptions.Edge, CGFloat)] = [
            (.left, point.x - area.minX), (.right, area.maxX - point.x),
            (.top, area.maxY - point.y), (.bottom, point.y - area.minY),
        ]
        return distances.min { $0.1 < $1.1 }!.0
    }

    /// Frame layout keeps the strip independent of the reader's minimum size.
    func dock(in area: NSRect, avoiding obstacle: NSRect? = nil) {
        lastArea = area
        lastObstacle = obstacle
        let edge = dragEdge ?? store.appConfiguration.layout.pdfToolbar.edge
        let vertical = edge.isVertical
        let height = edge == .right ? area.maxY - max(area.minY, obstacle?.maxY ?? area.minY) : area.height
        let capacity = max(54, (vertical ? height : area.width) - 18)
        if grip.vertical != vertical {
            grip.vertical = vertical
            grip.needsDisplay = true
        }
        var items: [(NSView, CGFloat)] = []
        var length: CGFloat = 24
        overflow.removeAll(keepingCapacity: true)
        for control in controls {
            let size: CGFloat
            if let button = control as? ReaderCardButton {
                size = vertical ? 26 : button.intrinsicContentSize.width
            } else if let label = control as? NSTextField {
                if vertical || capacity < 420 { continue }
                size = ceil(label.intrinsicContentSize.width) + 8
            } else {
                if items.isEmpty { continue }
                size = 5
            }
            items.append((control, size))
            length += size + 2
        }
        if length > capacity {
            let pinned = capacity >= 80 && items.last?.0 === pinnedButton ? items.removeLast() : nil
            length += 28
            while let (view, size) = items.last, length > capacity || view.identifier?.rawValue == "toolDivider" {
                if let button = view as? ReaderCardButton { overflow.insert(button, at: 0) }
                items.removeLast()
                length -= size + 2
            }
            items.append((more, 26))
            if let pinned { items.append(pinned) }
        }
        for control in controls {
            let hidden = !items.contains { $0.0 === control }
            if control.isHidden != hidden { control.isHidden = hidden }
        }
        more.isHidden = overflow.isEmpty
        let size = vertical ? CGSize(width: 36, height: length) : CGSize(width: length, height: 36)
        var origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        switch edge {
        case .top: origin.y = area.maxY - size.height - 9
        case .bottom: origin.y = area.minY + 9
        case .left: origin.x = area.minX + 9
        case .right: origin.x = area.maxX - size.width - 9
        }
        if let obstacle, (edge == .bottom || edge == .right),
           CGRect(origin: origin, size: size).intersects(obstacle.insetBy(dx: -4, dy: -4)) {
            origin.y = obstacle.maxY + 9
        }
        frame = CGRect(origin: CGPoint(x: floor(origin.x), y: floor(origin.y)), size: size)
        grip.frame = vertical ? NSRect(x: 5, y: length - 18, width: 26, height: 16)
                              : NSRect(x: 2, y: 5, width: 16, height: 26)
        var cursor: CGFloat = 19
        for (view, span) in items {
            let slot = vertical ? NSRect(x: 5, y: length - cursor - span, width: 26, height: span)
                                : NSRect(x: cursor, y: 5, width: span, height: 26)
            view.frame = view.identifier?.rawValue == "toolDivider"
                ? slot.insetBy(dx: vertical ? 5 : 2, dy: vertical ? 2 : 5)
                : slot
            if let label = view as? NSTextField {
                label.frame.size.height = ceil(label.intrinsicContentSize.height)
                label.frame.origin.y = round(slot.midY - label.frame.height / 2)
            }
            cursor += span + 2
        }
    }
}

extension CommandSurface {
    @MainActor func icon(for command: ShortcutCommand) -> NSImage? {
        if !isToolbar && self != .toolbarMenu { return nil }
        let symbol: String?
        switch command {
        case .findInDocument: symbol = "magnifyingglass"
        case .zoomOut: symbol = "minus.magnifyingglass"
        case .zoomIn: symbol = "plus.magnifyingglass"
        case .fitWidth: symbol = "arrow.left.and.right"
        case .highlightSelection: symbol = "highlighter"
        case .editPDF: symbol = "pencil.and.outline"
        case .organizePages: symbol = self == .overviewToolbar ? "rectangle.stack.badge.plus" : "square.grid.2x2"
        case .mergePDFs: symbol = "doc.on.doc"
        case .pdfStyle: symbol = "paintpalette"
        case .deletePDFObject: symbol = "trash"
        case .finishPDFEditing, .toggleAllPagesOverview: symbol = "checkmark"
        case .toolbarTop, .toolbarBottom, .toolbarLeft, .toolbarRight:
            var options = PDFToolbarOptions()
            options.apply(command)
            symbol = "rectangle.\(options.edge.rawValue)third.inset.filled"
        default:
            symbol = command.pdfTool?.symbol ?? PDFPageOrganizer.Command.allCases.first { $0.shortcut == command }?.icon
        }
        return symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }
}
