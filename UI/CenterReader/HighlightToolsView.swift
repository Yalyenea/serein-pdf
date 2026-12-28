import AppKit

final class HighlightToolsView: GlassSurfaceView {
    private let swatches = HighlightSwatches()
    private let divider = NSView()
    private let copyButton = ReaderCardButton()
    private let commentButton = ReaderCardButton()
    private let deleteButton = ReaderCardButton()
    var onCopy: (() -> Void)?
    var onComment: (() -> Void)?
    var onDelete: (() -> Void)?
    var onSelect: ((Int) -> Void)? {
        get { swatches.onSelect }
        set { swatches.onSelect = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = .init("highlightTools")
        divider.wantsLayer = true
        addSubview(swatches)
        addSubview(divider)
        for button in [copyButton, commentButton, deleteButton] {
            button.target = self
            button.action = #selector(pressed(_:))
            button.refusesFirstResponder = true
            button.imagePosition = .imageOnly
            addSubview(button)
        }
        copyButton.identifier = .init("highlightCopy")
        commentButton.identifier = .init("highlightComment")
        deleteButton.identifier = .init("highlightDelete")
        configure(copyButton, "doc.on.doc", L10n.text("Copy snippet", "复制摘录"))
        configure(deleteButton, "trash", L10n.text("Delete annotation", "删除批注"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: swatches.intrinsicContentSize.width + (copyButton.isHidden ? 75 : 101), height: 34)
    }

    func display(group: DocumentHighlightGroup, preferences: HighlightPreferences, canCopy: Bool, usesGlass: Bool) {
        copyButton.isHidden = !canCopy
        configure(commentButton, group.normalizedComment.isEmpty ? "text.bubble" : "square.and.pencil",
                  group.normalizedComment.isEmpty ? L10n.text("Add comment", "添加批注") : L10n.text("Edit comment", "编辑批注"))
        swatches.display(preferences.colors, selected: preferences.index(of: group.color))
        applyGlass(usesGlass, radius: 16)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NightModeStyle.primaryTextColor
            divider.layer?.backgroundColor = ink.withAlphaComponent(0.20).cgColor
            for button in [copyButton, commentButton, deleteButton] { button.contentTintColor = ink }
        }
        needsLayout = true
    }

    private func configure(_ button: ReaderCardButton, _ icon: String, _ title: String) {
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }

    override func layout() {
        super.layout()
        var x = bounds.maxX - 5
        for button in [deleteButton, commentButton, copyButton] where !button.isHidden {
            x -= 26
            button.frame = NSRect(x: x, y: bounds.midY - 13, width: 26, height: 26)
        }
        divider.frame = NSRect(x: x - 5.5, y: bounds.midY - 7, width: 1, height: 14)
        swatches.frame = NSRect(x: 7, y: bounds.midY - 13, width: max(0, x - 18), height: 26)
    }

    @objc private func pressed(_ sender: NSButton) {
        if sender === deleteButton { onDelete?() }
        else if sender === commentButton { onComment?() }
        else { onCopy?() }
    }
}
