import AppKit

/// A pane-local physical page counter with an inline jump field.
final class ReaderPageCounterView: NSView, NSTextFieldDelegate {
    private static let digitFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    var onBeginEditing: (() -> Void)?
    var onGoToPage: ((Int) -> Bool)?
    var onReturnFocus: (() -> Void)?
    var onEditingStateChanged: ((Bool) -> Void)?

    private let button = NSButton(title: "", target: nil, action: nil)
    private let field = NSTextField(string: "")
    private let total = NSTextField(labelWithString: "")
    private var pageIndex = 0
    private var pageCount = 0
    private var isChapter = false
    private(set) var isEditing = false
    private(set) var displayText = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = NSUserInterfaceItemIdentifier("readerPageCounter")
        isHidden = true

        button.isBordered = false
        button.alignment = .center
        button.target = self
        button.action = #selector(beginEditing)
        field.font = Self.digitFont
        field.alignment = .center
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.isHidden = true
        field.wantsLayer = true
        field.layer?.cornerRadius = 6
        total.font = field.font
        total.isHidden = true
        total.translatesAutoresizingMaskIntoConstraints = false
        total.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for control in [button, field] as [NSView] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
            NSLayoutConstraint.activate([
                control.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                control.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
        addSubview(total)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            total.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            total.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.trailingAnchor.constraint(equalTo: total.leadingAnchor, constant: -3),
        ])
        refreshLanguage()
        refreshThemeAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshThemeAppearance()
    }

    override var intrinsicContentSize: NSSize {
        // Reserve enough digits to enter the last page without shifting the status bar.
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.digitFont]
        let current = (displayText as NSString).size(withAttributes: attributes).width
        let last = ("\(pageCount) / \(pageCount)" as NSString).size(withAttributes: attributes).width
        return NSSize(width: max(46, ceil(max(current, last)) + 16), height: 24)
    }

    func update(pageIndex: Int, pageCount: Int, displayMode: ReaderDisplayMode, isChapter: Bool = false) {
        self.isChapter = isChapter
        guard pageCount > 0 else {
            cancelEditing(restoreFocus: false)
            self.pageCount = 0
            isHidden = true
            return
        }
        self.pageIndex = min(max(pageIndex, 0), pageCount - 1)
        self.pageCount = pageCount
        let range = Self.pageRange(pageIndex: self.pageIndex, pageCount: pageCount, displayMode: displayMode)
        let pages = range.lowerBound == range.upperBound
            ? "\(range.lowerBound)"
            : "\(range.lowerBound)–\(range.upperBound)"
        let text = "\(isChapter ? "§ " : "")\(pages) / \(pageCount)"
        guard displayText != text else { return }
        displayText = text
        total.stringValue = "/ \(pageCount)"
        button.setAccessibilityValue(displayText)
        refreshLanguage()
        invalidateIntrinsicContentSize()
        refreshThemeAppearance()
    }

    static func pageRange(pageIndex: Int, pageCount: Int, displayMode: ReaderDisplayMode) -> ClosedRange<Int> {
        let index = min(max(pageIndex, 0), max(pageCount - 1, 0))
        guard displayMode.usesTwoUpLayout, pageCount > 1 else { return (index + 1)...(index + 1) }
        if displayMode.usesBookLayout, index == 0 { return 1...1 }
        let lead = displayMode.usesBookLayout ? (index - 1) / 2 * 2 + 1 : index / 2 * 2
        return (lead + 1)...min(lead + 2, pageCount)
    }

    func refreshLanguage() {
        if isChapter {
            button.toolTip = L10n.text("Go to section", "跳转到分节")
            button.setAccessibilityLabel(L10n.text("Current section. Click to go to a section.", "当前分节。点击可跳转到指定分节。"))
            field.setAccessibilityLabel(L10n.text("Section number", "分节号"))
            field.toolTip = L10n.text("Enter a section from 1 to \(pageCount).", "输入 1 至 \(pageCount) 之间的分节号。")
            return
        }
        button.toolTip = L10n.text("Go to page", "跳转到页面")
        button.setAccessibilityLabel(L10n.text("Current page. Click to go to a page.", "当前页。点击可跳转到指定页面。"))
        field.setAccessibilityLabel(L10n.text("Page number", "页码"))
        field.toolTip = L10n.text("Enter a page from 1 to \(pageCount). Return to go, Escape to cancel.", "输入 1 至 \(pageCount) 之间的页码。按回车跳转，按 Esc 取消。")
    }

    func refreshThemeAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            field.textColor = NightModeStyle.primaryTextColor
            total.textColor = NightModeStyle.secondaryTextColor
            field.layer?.backgroundColor = NightModeStyle.primaryTextColor.withAlphaComponent(0.10).cgColor
            if let editor = field.currentEditor() as? NSTextView {
                editor.textColor = NightModeStyle.primaryTextColor
                editor.insertionPointColor = NightModeStyle.primaryTextColor
            }
            button.attributedTitle = NSAttributedString(string: displayText, attributes: [
                .font: Self.digitFont,
                .foregroundColor: NightModeStyle.secondaryTextColor,
            ])
        }
    }

    @objc func beginEditing() {
        guard pageCount > 0 else { return }
        if isEditing {
            field.selectText(nil)
            return
        }
        onBeginEditing?()
        isEditing = true
        field.stringValue = "\(pageIndex + 1)"
        button.isHidden = true
        field.isHidden = false
        total.isHidden = false
        onEditingStateChanged?(true)
        window?.layoutIfNeeded()
        field.selectText(nil)
    }

    @discardableResult
    func submitPageNumber(_ value: String) -> Bool {
        guard isEditing,
              let number = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...pageCount).contains(number),
              onGoToPage?(number - 1) == true else { return false }
        cancelEditing(restoreFocus: true)
        return true
    }

    func cancelEditing(restoreFocus: Bool = false) {
        guard isEditing else { return }
        isEditing = false
        if let editor = field.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(nil)
        }
        field.isHidden = true
        total.isHidden = true
        button.isHidden = false
        onEditingStateChanged?(false)
        if restoreFocus { onReturnFocus?() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            if !submitPageNumber(field.stringValue) {
                NSSound.beep()
                textView.selectAll(nil)
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancelEditing(restoreFocus: true)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        cancelEditing()
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        refreshThemeAppearance()
    }
}
