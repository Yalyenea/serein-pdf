import AppKit

struct PDFSignature: Codable, Equatable {
    let id: UUID
    let strokes: [[CGPoint]]

    init?(strokes: [[CGPoint]]) {
        let lines = strokes.filter { $0.count > 1 }
        guard !lines.isEmpty else { return nil }
        self.id = UUID()
        self.strokes = lines
    }
}

struct PDFSignatureStore {
    private static let key = "pdf.handwrittenSignatures"
    var defaults: UserDefaults = .standard

    func read() throws -> [PDFSignature] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return try PropertyListDecoder().decode([PDFSignature].self, from: data)
    }

    func save(_ signature: PDFSignature) throws {
        var entries = try read()
        entries.append(signature)
        defaults.set(try PropertyListEncoder().encode(entries), forKey: Self.key)
    }

    func remove(_ id: UUID) throws {
        let entries = try read().filter { $0.id != id }
        if entries.isEmpty { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(try PropertyListEncoder().encode(entries), forKey: Self.key) }
    }
}

final class PDFSignaturePad: NSView {
    var onChange: (() -> Void)?
    var isDrawingEnabled = true
    var strokes: [[CGPoint]] = [] { didSet { needsDisplay = true } }

    override func resetCursorRects() {
        if isDrawingEnabled { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = NightModeStyle.primaryTextColor
        let panel = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
        ink.withAlphaComponent(0.06).setFill()
        panel.fill()
        panel.addClip()
        let baseline = NSBezierPath()
        baseline.move(to: CGPoint(x: 21, y: 46))
        baseline.line(to: CGPoint(x: bounds.maxX - 21, y: 46))
        ink.withAlphaComponent(0.22).setStroke()
        baseline.lineWidth = 0.75
        baseline.stroke()
        if strokes.isEmpty {
            let hint = L10n.text("Sign here", "在这里签名") as NSString
            let attr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16),
                                                         .foregroundColor: ink.withAlphaComponent(0.42)]
            hint.draw(at: CGPoint(x: bounds.midX - hint.size(withAttributes: attr).width / 2, y: bounds.midY - 10),
                      withAttributes: attr)
        }
        ink.setStroke()
        for line in strokes {
            let path = PDFMarkup.path(line)
            path.lineWidth = 2.4
            path.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isDrawingEnabled else { return }
        strokes.append([convert(event.locationInWindow, from: nil)])
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDrawingEnabled, let last = strokes.last?.last else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), hypot(point.x - last.x, point.y - last.y) > 0.8 else { return }
        strokes[strokes.count - 1].append(point)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDrawingEnabled else { return }
        if strokes.last?.count == 1 { strokes.removeLast() }
        onChange?()
    }
}

final class PDFSignatureController: NSViewController {
    let pad = PDFSignaturePad()
    let remember = NSButton(checkboxWithTitle: L10n.text("Save on This Mac", "保存在这台 Mac 上"), target: nil, action: nil)
    private let surface = GlassSurfaceView()
    private let picker = NSPopUpButton()
    private let undo = ReaderCardButton()
    private let clear = ReaderCardButton()
    private let insert = NSButton()
    private let store: PDFSignatureStore
    private var saved: [PDFSignature]
    private var draft: [[CGPoint]] = []
    var onInsert: ((PDFSignature) -> Void)?

    init(store: PDFSignatureStore = PDFSignatureStore()) throws {
        self.store = store
        saved = try store.read()
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 426, height: 276)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(in parent: NSWindow, usesGlass: Bool) {
        loadViewIfNeeded()
        let panel = CompactPalettePanel(size: preferredContentSize, title: PDFMarkupTool.signature.label, surface: surface)
        panel.contentViewController = self
        panel.setContentSize(preferredContentSize)
        panel.isMovableByWindowBackground = false
        panel.level = parent.level
        panel.onKeyEvent = { [weak self] event in
            if event.keyCode == 53 { self?.cancelOperation(nil); return true }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "z" {
                self?.undoStroke()
                return true
            }
            return false
        }
        parent.beginSheet(panel) { _ in panel.orderOut(nil) }
        refreshTheme(usesGlass: usesGlass)
    }

    func refreshTheme(usesGlass: Bool) {
        guard let panel = surface.window as? CompactPalettePanel, let parent = panel.sheetParent else { return }
        panel.appearance = parent.effectiveAppearance
        panel.usesGlass = usesGlass
        panel.refreshSurface()
        SettingsChrome.apply(to: surface)
        pad.needsDisplay = true
    }

    override func loadView() {
        surface.frame.size = preferredContentSize
        view = surface
        surface.identifier = .init("signatureSheet")
        pad.identifier = .init("signaturePad")
        pad.setAccessibilityLabel(L10n.text("Draw your signature", "绘制签名"))
        pad.onChange = { [weak self] in self?.updateActions() }
        let heading = NSTextField(labelWithString: L10n.text("Signature", "手写签名"))
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        picker.controlSize = .small
        picker.target = self
        picker.action = #selector(selectSignature)
        picker.identifier = .init("savedSignatures")
        undo.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: L10n.text("Undo", "撤销"))
        undo.target = self
        undo.action = #selector(undoStroke)
        clear.target = self
        clear.action = #selector(clearOrRemove)
        let header = NSStackView(views: [heading, NSView(), picker, undo, clear])
        let cancel = NSButton(title: L10n.text("Cancel", "取消"), target: self, action: #selector(cancelOperation(_:)))
        cancel.keyEquivalent = "\u{1b}"
        insert.title = L10n.text("Insert", "插入")
        insert.target = self
        insert.action = #selector(insertSignature)
        insert.keyEquivalent = "\r"
        insert.bezelStyle = .rounded
        remember.controlSize = .small
        let footer = NSStackView(views: [remember, NSView(), cancel, insert])
        for row in [header, pad, footer] {
            surface.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            row.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16).isActive = true
            row.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: surface.topAnchor, constant: 11),
            header.heightAnchor.constraint(equalToConstant: 28),
            pad.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            pad.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -13),
            footer.heightAnchor.constraint(equalToConstant: 26),
        ])
        populate(selected: saved.count)
    }

    private var selected: PDFSignature? {
        let index = picker.indexOfSelectedItem - 1
        return saved.indices.contains(index) ? saved[index] : nil
    }

    private func populate(selected index: Int) {
        picker.removeAllItems()
        picker.addItem(withTitle: L10n.text("New Signature", "新签名"))
        for i in saved.indices {
            picker.addItem(withTitle: L10n.text("Signature \(i + 1)", "签名 \(i + 1)"))
        }
        picker.selectItem(at: index)
        picker.isHidden = saved.isEmpty
        selectSignature()
    }

    @objc private func selectSignature() {
        if pad.isDrawingEnabled { draft = pad.strokes }
        pad.strokes = selected?.strokes ?? draft
        pad.isDrawingEnabled = selected == nil
        pad.window?.invalidateCursorRects(for: pad)
        remember.isHidden = selected != nil
        undo.isHidden = selected != nil
        clear.title = selected == nil ? L10n.text("Clear", "清空") : L10n.text("Remove from Mac", "从本机移除")
        SettingsChrome.apply(to: clear)
        updateActions()
    }

    private func updateActions() {
        undo.isEnabled = !pad.strokes.isEmpty
        clear.isEnabled = !pad.strokes.isEmpty
        insert.isEnabled = !pad.strokes.isEmpty
    }

    @objc private func undoStroke() {
        guard pad.isDrawingEnabled, !pad.strokes.isEmpty else { return }
        pad.strokes.removeLast()
        updateActions()
    }

    @objc private func clearOrRemove() {
        guard let selected, let sheet = view.window else {
            pad.strokes.removeAll()
            updateActions()
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.text("Remove this saved signature?", "移除本机保存的这份签名？")
        alert.informativeText = L10n.text("Signatures already in your PDFs are unchanged.", "已插入 PDF 的签名会保留。")
        alert.addButton(withTitle: L10n.text("Remove", "移除"))
        alert.addButton(withTitle: L10n.text("Cancel", "取消"))
        alert.beginSheetModal(for: sheet) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            do {
                try self.store.remove(selected.id)
                self.saved = try self.store.read()
                self.populate(selected: 0)
            } catch { NSAlert(error: error).beginSheetModal(for: sheet) }
        }
    }

    @objc func insertSignature() {
        guard let sheet = view.window, let result = selected ?? PDFSignature(strokes: pad.strokes) else { return }
        if selected == nil, remember.state == .on {
            do { try store.save(result) }
            catch { NSAlert(error: error).beginSheetModal(for: sheet); return }
        }
        sheet.sheetParent?.endSheet(sheet)
        onInsert?(result)
    }

    override func cancelOperation(_ sender: Any?) {
        if let sheet = view.window { sheet.sheetParent?.endSheet(sheet, returnCode: .cancel) }
    }
}
