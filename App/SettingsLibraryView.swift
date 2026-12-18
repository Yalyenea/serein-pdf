import AppKit

final class SettingsLibraryView: NSView {
    var onChange: (([URL]) -> Void)?
    private var folders: [URL] = []
    private var content: NSView?

    func update(_ urls: [URL]) {
        guard content == nil || urls != folders else { return }
        folders = urls
        content?.removeFromSuperview()
        let page = urls.isEmpty ? makeEmptyState() : makeList()
        page.translatesAutoresizingMaskIntoConstraints = false
        addSubview(page)
        content = page
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: topAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor),
            page.trailingAnchor.constraint(equalTo: trailingAnchor),
            page.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        SettingsChrome.apply(to: page)
    }

    private func addButton() -> NSButton {
        let button = SettingsListActionButton(label: L10n.text("Add Folder…", "添加文件夹…"),
                                               target: self, action: #selector(addLibraryFolder(_:)))
        button.identifier = .init("addLibraryFolder")
        button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        button.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.widthAnchor.constraint(equalToConstant: SettingsListActionButton.textWidth).isActive = true
        return button
    }

    private func makeEmptyState() -> NSView {
        let page = NSView()
        let icon = NSImageView(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 32, weight: .light)
        icon.setAccessibilityHidden(true)
        let title = NSTextField(labelWithString: L10n.text("No folders yet", "尚未添加文件夹"))
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let hint = NSTextField(labelWithString: L10n.text("Add a folder to browse its PDFs in the library.",
                                                        "添加文件夹后，即可在资料库中浏览其中的 PDF。"))
        hint.font = .systemFont(ofSize: 13)
        SettingsChrome.setTextStyle(.secondary, for: hint)
        let stack = NSStackView(views: [icon, title, hint, addButton()])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(16, after: hint)
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: page.centerYAnchor, constant: 26),
        ])
        return page
    }

    private func makeList() -> NSView {
        let page = NSView()
        let header = NSTextField(labelWithString: L10n.text("PDF folders", "PDF 文件夹"))
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        let add = addButton()
        let list = SettingsForm.page([SettingsForm.group(folders.map(makeLibraryFolderRow))])
        for component in [header, add, list] {
            component.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(component)
        }
        NSLayoutConstraint.activate([
            add.topAnchor.constraint(equalTo: page.topAnchor),
            add.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            header.centerYAnchor.constraint(equalTo: add.centerYAnchor),
            header.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            list.topAnchor.constraint(equalTo: add.bottomAnchor, constant: 10),
            list.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: page.bottomAnchor),
        ])
        return page
    }

    private func makeLibraryFolderRow(for folderURL: URL) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: FileManager.default.displayName(atPath: folderURL.path))
        name.font = .systemFont(ofSize: 13, weight: .medium)
        let path = NSTextField(labelWithString: (folderURL.path as NSString).abbreviatingWithTildeInPath)
        path.font = .systemFont(ofSize: 12)
        SettingsChrome.setTextStyle(.secondary, for: path)
        let labels = NSStackView(views: [name, path])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [name, path] {
            // Truncate the folder text before AppKit widens the settings window.
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingMiddle
            label.cell?.wraps = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        labels.spacing = 2
        labels.clipsToBounds = true
        labels.toolTip = folderURL.path
        labels.translatesAutoresizingMaskIntoConstraints = false
        let folderSymbol = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))!
        let icon = NSImageView(image: folderSymbol)
        icon.setAccessibilityHidden(true)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let removeButton = SettingsListActionButton(
            label: L10n.text("Remove", "移除"), target: self, action: #selector(removeLibraryFolder(_:))
        )
        removeButton.identifier = NSUserInterfaceItemIdentifier(folderURL.path)
        removeButton.setAccessibilityLabel(L10n.text("Remove \(name.stringValue) from Library", "从资料库移除\(name.stringValue)"))
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        for component in [icon, labels, removeButton] {
            row.addSubview(component)
        }

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SettingsFormMetrics.horizontalInset),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -18),

            removeButton.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -8),
            removeButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 76),

            row.heightAnchor.constraint(equalToConstant: 54),
        ])

        return row
    }

    @objc
    private func addLibraryFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.message = L10n.text("Choose folders whose PDFs should appear in the library.", "选择需要在资料库中显示 PDF 的文件夹。")

        guard panel.runModal() == .OK else { return }

        var folderURLs = folders
        var seenPaths = Set(folderURLs.map { $0.standardizedFileURL.path })
        for url in panel.urls.map(\.standardizedFileURL) {
            guard seenPaths.insert(url.path).inserted else { continue }
            folderURLs.append(url)
        }
        onChange?(folderURLs)
    }

    @objc
    private func removeLibraryFolder(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onChange?(
            folders.filter { $0.standardizedFileURL.path != path }
        )
    }
}
