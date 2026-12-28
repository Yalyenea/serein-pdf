import AppKit

/// Rebuild check marks from the shared configuration when the menu opens.
@MainActor
final class PDFToolbarMenu: NSMenu, NSMenuDelegate {
    private let options: () -> PDFToolbarOptions
    private let change: (PDFToolbarOptions) -> Void

    init(options: @escaping () -> PDFToolbarOptions, change: @escaping (PDFToolbarOptions) -> Void) {
        self.options = options
        self.change = change
        super.init(title: L10n.text("PDF Toolbar", "PDF 工具栏"))
        delegate = self
        for mode in PDFToolbarOptions.Visibility.allCases {
            let item = addItem(withTitle: mode.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
        }
        addItem(.separator())
        for edge in PDFToolbarOptions.Edge.allCases {
            let item = addItem(withTitle: edge.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = edge
            item.image = NSImage(systemSymbolName: "rectangle.\(edge.rawValue)third.inset.filled", accessibilityDescription: nil)
        }
        menuNeedsUpdate(self)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let current = options()
        for item in items {
            if let visibility = item.representedObject as? PDFToolbarOptions.Visibility {
                item.state = current.visibility == visibility ? .on : .off
            } else if let edge = item.representedObject as? PDFToolbarOptions.Edge {
                item.state = current.edge == edge ? .on : .off
            }
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        var next = options()
        if let mode = sender.representedObject as? PDFToolbarOptions.Visibility { next.visibility = mode }
        if let edge = sender.representedObject as? PDFToolbarOptions.Edge { next.edge = edge }
        change(next)
    }
}
