import AppKit

@MainActor
final class PDFToolbarMenu: NSMenu {
    private var options: PDFToolbarOptions
    private let change: (PDFToolbarOptions) -> Void

    init(configuration: AppConfiguration, change: @escaping (PDFToolbarOptions) -> Void) {
        self.options = configuration.layout.pdfToolbar
        self.change = change
        super.init(title: ShortcutSection.pdfToolbar.title)
        for command in CommandSurface.toolbarMenu.commands {
            if command == .toolbarTop { addItem(.separator()) }
            let item = addItem(withTitle: command.toolbarLabel!, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.image = CommandSurface.toolbarMenu.icon(for: command)
            item.bind(command)
            item.state = options.isSelected(command) ? .on : .off
        }
        configuration.arrange(self, for: .toolbarMenu)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let command = sender.boundCommand else { return }
        options.apply(command)
        change(options)
    }
}
