import AppKit

@MainActor
enum SettingsChrome {
    enum TextStyle: Int {
        case primary, secondary, tertiary, error
    }

    private static let labelStyles = NSMapTable<NSTextField, NSNumber>.weakToStrongObjects()
    private static var cachedColors: (snapshot: ThemeSnapshot, appearance: NSAppearance, colors: Colors)?

    static func setTextStyle(_ style: TextStyle, for label: NSTextField) {
        labelStyles.setObject(NSNumber(value: style.rawValue), forKey: label)
        apply(to: label)
    }

    static func applyPopover(to view: NSView, usesGlass: Bool) {
        // NSPopover provides the glass and arrow. Opaque tint preserves contrast
        // when the user picks a background opposite to the system appearance.
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let background = NightModeStyle.readerBackdropColor
            let dark = ThemeHexColor(color: background)!.components.luminance <= 0.179
            let matches = dark == (view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            view.layer?.backgroundColor = background.withAlphaComponent(usesGlass && matches ? 0.32 : 1).cgColor
            apply(to: view)
        }
    }

    static func apply(to root: NSView) {
        // A native control can have its own appearance to match an inverted custom
        // background. The enclosing window still selects the Serein theme.
        let appearance = root.window?.contentView?.effectiveAppearance
            ?? root.superview?.effectiveAppearance ?? root.effectiveAppearance
        let colors = colors(for: appearance)
        if let workspace = root as? SettingsWorkspaceView {
            if root.window?.backgroundColor != colors.background {
                root.window?.backgroundColor = colors.background
            }
            setBackground(workspace.usesGlass ? .clear : colors.background, on: root)
        }
        apply(to: root, colors: colors)
    }

    private static func colors(for appearance: NSAppearance) -> Colors {
        let snapshot = ThemeManager.shared.snapshot
        if let cachedColors, cachedColors.snapshot == snapshot, cachedColors.appearance == appearance {
            return cachedColors.colors
        }
        var colors: Colors!
        appearance.performAsCurrentDrawingAppearance {
            colors = Colors(snapshot: snapshot, appearance: appearance)
        }
        cachedColors = (snapshot, appearance, colors)
        return colors
    }

    private static func apply(to view: NSView, colors: Colors, isShortcut: Bool = false) {
        if #available(macOS 26, *), let glass = view as? NSGlassEffectView {
            glass.refreshSelectionTint()
            return
        }
        switch view.identifier?.rawValue {
        case "shortcutSearchBar":
            setBackground(colors.input.background, on: view)
            let focused = (view as? SettingsShortcutSearchView)?.isSearching == true
            view.layer?.borderWidth = focused ? 1 : 0.5
            view.layer?.borderColor = colors.primary.withAlphaComponent(focused ? 0.4 : 0.1).cgColor
        case "settingsGroupSurface":
            setBackground(colors.groupSurface, on: view)
            view.layer?.cornerRadius = 9
            view.layer?.cornerCurve = .continuous
            view.layer?.borderWidth = 0.5
            view.layer?.borderColor = colors.rowDivider.cgColor
        case "settingsRowDivider":
            setBackground(colors.rowDivider, on: view)
            return
        case "settingsDivider":
            setBackground(colors.divider, on: view)
            return
        default:
            break
        }

        switch view {
        case let material as ReaderWindowMaterial:
            material.refreshTint()
        case let panel as WorkspacePanelView:
            panel.refreshChromeColors()
            panel.subviews.forEach { apply(to: $0, colors: colors) }
        case let placement as SettingsTabPlacementView:
            placement.refreshChromeColors()
        case let sidebar as SidebarMaterialView:
            sidebar.applySurface()
            sidebar.subviews.forEach { apply(to: $0, colors: colors) }
        case let scrollView as NSScrollView:
            // Only the document view belongs to Settings. AppKit owns the clip
            // view, scrollers and any transient views used during scrolling.
            let knobStyle: NSScroller.KnobStyle = switch colors.nativeAppearance?.name {
            case .darkAqua: .light
            case .aqua: .dark
            default: .default
            }
            if let scroller = scrollView.verticalScroller, scroller.knobStyle != knobStyle { scroller.knobStyle = knobStyle }
            if let scroller = scrollView.horizontalScroller, scroller.knobStyle != knobStyle { scroller.knobStyle = knobStyle }
            if let content = scrollView.documentView {
                apply(to: content, colors: colors, isShortcut: isShortcut)
            }
        case let field as NSTextField:
            if field.isEditable {
                applyInputColors(to: field, colors: colors)
            } else {
                let style = isShortcut ? .secondary : textStyle(for: field)
                let color = colors.text(for: style)
                if field.textColor != color { field.textColor = color }
            }
        case let selector as SettingsPopUpButton:
            applyNativeAppearance(to: selector, colors: colors)
            selector.applyTheme(text: colors.primary, arrow: colors.secondary,
                                hover: colors.input.background, hoverText: colors.input.text)
        case let toggle as SettingsSwitch:
            applyNativeAppearance(to: toggle, colors: colors)
            toggle.applyTheme(onTrack: colors.onTrack, offTrack: colors.offTrack, border: colors.input.border,
                              onThumb: colors.onThumb, offThumb: colors.offThumb, focus: colors.primary)
        case let capture as SettingsShortcutCaptureButton:
            capture.refreshChromeColors(
                text: colors.primary,
                hover: (colors.input.text, colors.input.background),
                recording: (colors.input.selectionText, colors.input.selectionBackground)
            )
        case let button as NSButton:
            applyButtonColors(to: button, colors: colors)
        case let slider as NSSlider:
            applyNativeAppearance(to: slider, colors: colors)
            if slider.trackFillColor != colors.onTrack { slider.trackFillColor = colors.onTrack }
            (slider as? ReaderSlider)?.tickColor = colors.primary
        case is NSStepper, is NSSegmentedControl, is NSColorWell:
            applyNativeAppearance(to: view, colors: colors)
        case let imageView as NSImageView:
            if imageView.contentTintColor != colors.secondary { imageView.contentTintColor = colors.secondary }
        default:
            let isShortcut = isShortcut || view is ShortcutSequenceView
            view.subviews.forEach { apply(to: $0, colors: colors, isShortcut: isShortcut) }
        }
    }

    private static func textStyle(for label: NSTextField) -> TextStyle {
        labelStyles.object(forKey: label).flatMap { TextStyle(rawValue: $0.intValue) } ?? .primary
    }

    private static func applyButtonColors(to button: NSButton, colors: Colors) {
        applyNativeAppearance(to: button, colors: colors)
        if let button = button as? SettingsCategoryButton {
            let isSelected = button.state == .on
            let foreground = isSelected ? colors.selectedNavigationText : colors.navigationText
            let idleFill = button.isHovered ? colors.navigationHover : NSColor.clear
            let selection = button.usesGlass ? NSColor.clear : colors.navigationSelection
            setBackground(isSelected ? selection : idleFill, on: button)
            button.layer?.cornerRadius = button.usesGlass ? TabChrome.glassRadius : 0
            button.ruleColor = colors.navigationRule
            button.needsDisplay = true
            applyButtonContentColor(foreground, to: button)
        } else if button.identifier?.rawValue == "shortcutSearchKeyboard" {
            let active = button.state == .on
            setBackground(active ? colors.input.selectionBackground : .clear, on: button)
            applyButtonContentColor(active ? colors.input.selectionText : colors.secondary, to: button)
        } else if button.identifier?.rawValue == "addLibraryFolder" {
            setBackground(colors.input.background, on: button)
            button.layer?.cornerRadius = 7
            applyButtonContentColor(colors.input.text, to: button)
        } else if !button.isBordered {
            applyButtonContentColor(button.title.isEmpty ? colors.secondary : colors.primary, to: button)
        } else if button.bezelStyle == .inline, button.image != nil, button.title.isEmpty {
            button.isBordered = false
            applyButtonContentColor(colors.secondary, to: button)
        }
    }

    static func applyButtonContentColor(_ color: NSColor, to button: NSButton) {
        if button.contentTintColor != color { button.contentTintColor = color }
        let title = button.attributedTitle
        guard title.length > 0 else { return }
        if title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == color { return }
        let styledTitle = NSMutableAttributedString(attributedString: title)
        styledTitle.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: title.length))
        button.attributedTitle = styledTitle
    }

    private static func applyNativeAppearance(to view: NSView, colors: Colors) {
        if view.appearance?.name != colors.nativeAppearance?.name {
            view.appearance = colors.nativeAppearance
        }
    }

    private static func setBackground(_ color: NSColor, on view: NSView) {
        if !view.wantsLayer { view.wantsLayer = true }
        let background = color.cgColor
        if view.layer?.backgroundColor != background { view.layer?.backgroundColor = background }
    }

    private static func applyInputColors(to field: NSTextField, colors: Colors) {
        applyNativeAppearance(to: field, colors: colors)
        let style = colors.input
        if field.textColor != style.text { field.textColor = style.text }
        if field.backgroundColor != style.background { field.backgroundColor = style.background }
        if let search = field as? NSSearchField, let font = search.font,
           let placeholder = search.placeholderAttributedString?.string ?? search.placeholderString, !placeholder.isEmpty,
           search.placeholderAttributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != style.placeholder {
            search.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: style.placeholder, .font: font])
        }
        if let cell = field.cell as? SearchCell, cell.style != style {
            cell.style = style
            let symbols = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                .applying(.init(paletteColors: [style.placeholder]))
            cell.searchButtonCell?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbols)
            cell.cancelButtonCell?.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbols)
            field.needsDisplay = true
        }
        if let cell = field.cell as? NumberCell, cell.style != style {
            cell.style = style
            field.needsDisplay = true
        }
        if let editor = field.currentEditor() { style.apply(to: editor) }
    }

    private struct Colors {
        let background: NSColor
        let groupSurface: NSColor
        let rowDivider: NSColor
        let divider: NSColor
        let primary: NSColor
        let secondary: NSColor
        let tertiary: NSColor
        let error: NSColor
        let navigationSelection: NSColor
        let navigationHover: NSColor
        let navigationRule: NSColor
        let navigationText: NSColor
        let selectedNavigationText: NSColor
        let onTrack: NSColor
        let offTrack: NSColor
        let onThumb: NSColor
        let offThumb: NSColor
        let input: InputStyle
        let nativeAppearance: NSAppearance?

        init(snapshot: ThemeSnapshot, appearance: NSAppearance) {
            let descriptor = snapshot.descriptor(for: appearance)
            func color(_ role: ThemeColorRole) -> NSColor {
                descriptor.color(for: role, appearance: appearance).usingColorSpace(.sRGB)!
            }

            background = color(.splitBackground)
            let sidebar = color(.readerBackdrop)
            divider = color(.chromeDivider)
            primary = color(.primaryText)
            groupSurface = sidebar.blended(withFraction: 0.035, of: primary.withAlphaComponent(1))!
            rowDivider = primary.withAlphaComponent(0.12)

            // Match native controls to the surface even when a custom window
            // background reverses the lightness of the selected Serein theme.
            let surfaceIsDark = ThemeHexColor(color: background)!.components.luminance <= 0.179
            let appearanceIsDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let matchesAppearance = surfaceIsDark == appearanceIsDark
            nativeAppearance = matchesAppearance ? nil : NSAppearance(named: surfaceIsDark ? .darkAqua : .aqua)
            let secondaryText = color(.secondaryText)
            let tertiaryText = color(.tertiaryText)
            // The same secondary labels appear on the window, panel and grouped rows.
            let surfaces = [background, sidebar, groupSurface]
            func readableLabel(_ preferred: NSColor) -> NSColor {
                surfaces.reduce(preferred) { Self.textColor($0, on: $1) }
            }
            secondary = readableLabel(secondaryText)
            tertiary = readableLabel(tertiaryText)
            let accent = descriptor.highlightPalette.color(for: .pink).withAlphaComponent(1)
            onTrack = Self.textColor(accent, on: groupSurface)
            offTrack = groupSurface.blended(withFraction: 0.10, of: primary.withAlphaComponent(1))!
            onThumb = Self.textColor(groupSurface, on: onTrack)
            offThumb = Self.textColor(secondaryText, on: offTrack)
            let errorRed = NSColor.systemRed.usingColorSpace(.sRGB)!
            let errorTint = errorRed.blended(withFraction: 0.3, of: primary.withAlphaComponent(1))!
            error = Self.textColor(errorTint, on: background)
            let highlight = color(.selectedChromeBackground)
            navigationSelection = sidebar.blended(withFraction: TabChrome.selectionOpacity, of: highlight.withAlphaComponent(1))!
            navigationHover = sidebar.blended(withFraction: TabChrome.hoverOpacity, of: highlight.withAlphaComponent(1))!
            navigationRule = secondaryText.withAlphaComponent(TabChrome.ruleOpacity)
            navigationText = Self.textColor(secondary, on: sidebar)
            selectedNavigationText = Self.textColor(primary, on: navigationSelection)

            let inputBackground = background.blended(withFraction: 0.05, of: primary.withAlphaComponent(1))!
            let selectionBackground = inputBackground.blended(withFraction: 0.28, of: primary.withAlphaComponent(1))!
            input = InputStyle(
                background: inputBackground,
                border: color(.chromeStroke),
                text: Self.textColor(primary, on: inputBackground),
                placeholder: Self.textColor(secondary, on: inputBackground),
                selectionBackground: selectionBackground,
                selectionText: Self.textColor(primary, on: selectionBackground)
            )
        }

        func text(for style: TextStyle) -> NSColor {
            switch style {
            case .primary: primary
            case .secondary: secondary
            case .tertiary: tertiary
            case .error: error
            }
        }

        private static func textColor(_ preferred: NSColor, on background: NSColor) -> NSColor {
            let displayed = background.blended(withFraction: preferred.alphaComponent, of: preferred.withAlphaComponent(1))!
            let surface = ThemeHexColor(color: background)!.components
            let foreground = ThemeHexColor(color: displayed)!.components
            let readable = surface.contrastingText(preferred: foreground)
            guard readable != foreground else { return displayed }
            // Preserve the preset's text hue. Move only as far toward black or white as legibility requires.
            var low: CGFloat = 0
            var high: CGFloat = 1
            for _ in 0..<8 {
                let fraction = (low + high) / 2
                let candidate = foreground.mixed(with: readable, fraction: fraction)
                if surface.contrastingText(preferred: candidate) == candidate {
                    high = fraction
                } else {
                    low = fraction
                }
            }
            let result = foreground.mixed(with: readable, fraction: high)
            return NSColor(srgbRed: result.red, green: result.green, blue: result.blue, alpha: 1)
        }
    }

    private struct InputStyle: Equatable {
        let background: NSColor
        let border: NSColor
        let text: NSColor
        let placeholder: NSColor
        let selectionBackground: NSColor
        let selectionText: NSColor

        func draw(in frame: NSRect, cornerRadius: CGFloat) {
            background.setFill()
            NSBezierPath(roundedRect: frame, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            border.withAlphaComponent(0.38).setStroke()
            let radius = cornerRadius - 0.25
            let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
            outline.lineWidth = 0.5
            outline.stroke()
        }

        @MainActor
        func apply(to editor: NSText) {
            guard let editor = editor as? NSTextView else { return }
            if editor.textColor != text { editor.textColor = text }
            if editor.backgroundColor != background { editor.backgroundColor = background }
            if editor.insertionPointColor != text { editor.insertionPointColor = text }
            if editor.selectedTextAttributes[.backgroundColor] as? NSColor != selectionBackground
                || editor.selectedTextAttributes[.foregroundColor] as? NSColor != selectionText {
                editor.selectedTextAttributes = [.foregroundColor: selectionText, .backgroundColor: selectionBackground]
            }
        }
    }

    final class SearchField: NSSearchField {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            cell = SearchCell(textCell: "")
            // AppKit reserves the icon slots and centers the field editor only in bezeled mode.
            isBezeled = true
            bezelStyle = .roundedBezel
            isEditable = true
            isSelectable = true
            drawsBackground = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }

    final class NumberField: NSTextField {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            cell = NumberCell(textCell: "")
            isEditable = true
            isSelectable = true
            isBezeled = true
            drawsBackground = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }

    private final class SearchCell: NSSearchFieldCell {
        var style: InputStyle?

        override func searchTextRect(forBounds rect: NSRect) -> NSRect {
            super.searchTextRect(forBounds: rect).divided(atDistance: 4, from: .minXEdge).remainder
        }

        override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
            drawInterior(withFrame: cellFrame, in: controlView)
        }

        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let editor = super.setUpFieldEditorAttributes(textObj)
            style?.apply(to: editor)
            return editor
        }
    }

    private final class NumberCell: NSTextFieldCell {
        var style: InputStyle?

        override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
            style?.draw(in: cellFrame, cornerRadius: 4)
            drawInterior(withFrame: cellFrame, in: controlView)
        }

        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let editor = super.setUpFieldEditorAttributes(textObj)
            style?.apply(to: editor)
            return editor
        }
    }
}
