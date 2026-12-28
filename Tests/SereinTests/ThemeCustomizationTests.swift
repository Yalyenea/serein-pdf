import AppKit
import Foundation
import Testing
@testable import Serein

@Suite(.serialized)
@MainActor
struct ThemeCustomizationTests {
    @Test
    func hexColorsRequireSixASCIIHexDigitsAndNormalizeCase() throws {
        let color = try #require(ThemeHexColor(hex: "#A1b2C3"))
        #expect(color.hexString == "#a1b2c3")
        #expect(color.components == ThemeRGBComponents(hex: 0xa1b2c3))
        #expect(ThemeHexColor(hex: "#000000")?.components == ThemeRGBComponents(hex: 0x000000))
        #expect(ThemeHexColor(hex: "#FFFFFF")?.hexString == "#ffffff")

        for invalid in ["", "a1b2c3", "#fff", "#12345678", "#gg0000", " #123456", "#123456 ", "#１２３４５６"] {
            #expect(ThemeHexColor(hex: invalid) == nil, "Accepted invalid color: \(invalid)")
        }
    }

    @Test
    func everyThemeRoundTripsThroughTOMLAndParticipatesInTheCycle() throws {
        #expect(LightTheme.allCases.count == 17)
        #expect(DarkTheme.allCases.count == 28)
        #expect(Set(ThemeRegistry.lightThemes.keys) == Set(LightTheme.allCases))
        #expect(Set(ThemeRegistry.darkThemes.keys) == Set(DarkTheme.allCases))

        var configuration = AppConfiguration.default
        var nextLight = LightTheme.allCases[0]
        for theme in LightTheme.allCases {
            #expect(nextLight == theme)
            nextLight = nextLight.toggled
            configuration.appearance.lightTheme = theme
            let restored = try AppConfigurationParser().parse(AppConfigurationFile.render(configuration))
            #expect(restored == configuration)
        }
        #expect(nextLight == LightTheme.allCases[0])

        var nextDark = DarkTheme.allCases[0]
        for theme in DarkTheme.allCases {
            #expect(nextDark == theme)
            nextDark = nextDark.toggled
            configuration.appearance.darkTheme = theme
            let restored = try AppConfigurationParser().parse(AppConfigurationFile.render(configuration))
            #expect(restored == configuration)
        }
        #expect(nextDark == DarkTheme.allCases[0])
    }

    @Test
    func customBackgroundsPersistIndependentlyAndCanBeCleared() throws {
        let root = try TestPDFFixtures.makeRootDirectory(prefix: "theme-background-config")
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("config.toml")
        let store = try AppConfigurationStore(fileURL: fileURL)
        var configuration = AppConfiguration.default
        configuration.appearance.lightTheme = .everforest
        configuration.appearance.darkTheme = .catppuccin
        configuration.appearance.lightBackground = ThemeBackgroundOverrides(
            page: ThemeHexColor(hex: "#FAEEDD"),
            window: ThemeHexColor(hex: "#DDDDEE")
        )
        configuration.appearance.darkBackground = ThemeBackgroundOverrides(
            page: ThemeHexColor(hex: "#121827"),
            window: ThemeHexColor(hex: "#242131")
        )
        try store.save(configuration)

        #expect(try AppConfigurationStore(fileURL: fileURL).load() == configuration)
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(content.contains("light_page_background = \"#faeedd\""))
        #expect(content.contains("light_window_background = \"#ddddee\""))
        #expect(content.contains("dark_page_background = \"#121827\""))
        #expect(content.contains("dark_window_background = \"#242131\""))

        configuration.appearance.lightBackground = .init()
        try store.save(configuration)
        let cleared = try AppConfigurationStore(fileURL: fileURL).load()
        #expect(cleared == configuration)
        #expect(cleared.appearance.lightBackground == ThemeBackgroundOverrides())
        #expect(cleared.appearance.darkBackground.page?.hexString == "#121827")
        #expect(cleared.appearance.darkBackground.window?.hexString == "#242131")
        let clearedContent = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(clearedContent.contains("light_page_background = \"\""))
        #expect(clearedContent.contains("light_window_background = \"\""))
    }

    @Test
    func existingThemeConfigurationGainsEmptyOverridesWithoutChangingSelections() throws {
        let root = try TestPDFFixtures.makeRootDirectory(prefix: "theme-background-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("config.toml")
        try """
        [appearance]
        mode = "dark"
        light_theme = "rose_pine_dawn"
        dark_theme = "normal"
        """.write(to: fileURL, atomically: true, encoding: .utf8)

        let loaded = try AppConfigurationStore(fileURL: fileURL).load()
        #expect(loaded.appearance.mode == .dark)
        #expect(loaded.appearance.lightTheme == .rosePineDawn)
        #expect(loaded.appearance.darkTheme == .normal)
        #expect(loaded.appearance.lightBackground == ThemeBackgroundOverrides())
        #expect(loaded.appearance.darkBackground == ThemeBackgroundOverrides())
        let rewritten = try String(contentsOf: fileURL, encoding: .utf8)
        for key in backgroundKeys {
            #expect(rewritten.contains("\(key) = \"\""))
        }
        #expect(try AppConfigurationStore(fileURL: fileURL).load() == loaded)
    }

    @Test
    func invalidBackgroundValuesAreRejectedForEveryConfigurationKey() throws {
        for key in backgroundKeys {
            for value in ["#fff", "123456", "#12345g", "#12345678", " #123456"] {
                #expect(throws: (any Error).self) {
                    try AppConfigurationParser().parse("[appearance]\n\(key) = \"\(value)\"")
                }
            }
            let cleared = try AppConfigurationParser().parse("[appearance]\n\(key) = \"\"")
            #expect(cleared.appearance.lightBackground == ThemeBackgroundOverrides())
            #expect(cleared.appearance.darkBackground == ThemeBackgroundOverrides())
        }
    }

    @Test
    func invalidPersistedColorIsReportedWithoutRewritingTheFile() throws {
        let root = try TestPDFFixtures.makeRootDirectory(prefix: "theme-background-invalid")
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("config.toml")
        let invalid = "[appearance]\nlight_page_background = \"#notrgb\"\n"
        try invalid.write(to: fileURL, atomically: true, encoding: .utf8)

        #expect(throws: (any Error).self) {
            try AppConfigurationStore(fileURL: fileURL).load()
        }
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == invalid)
    }

    @Test
    func settingsMenusExposeAllThemeVariantsWithTheirStableIDs() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(configuration: .default) { _ in }
        defer { controller.close() }
        let content = try #require(controller.window?.contentView)
        let light: NSPopUpButton = try control("lightThemePopUp", in: content)
        let dark: NSPopUpButton = try control("darkThemePopUp", in: content)

        #expect(light.itemArray.compactMap { $0.representedObject as? String } == LightTheme.allCases.map(\.rawValue))
        #expect(dark.itemArray.compactMap { $0.representedObject as? String } == DarkTheme.allCases.map(\.rawValue))
        #expect(light.selectedItem?.representedObject as? String == LightTheme.normal.rawValue)
        #expect(dark.selectedItem?.representedObject as? String == DarkTheme.rosePineMoon.rawValue)

        controller.showWindow(nil)
        controller.selectPage(.appearance)
        light.selectItem(withTitle: try #require(LightTheme.allCases.map(\.menuTitle).max { $0.count < $1.count }))
        dark.selectItem(withTitle: try #require(DarkTheme.allCases.map(\.menuTitle).max { $0.count < $1.count }))
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        content.layoutSubtreeIfNeeded()
        let pairedWidth = max(light.intrinsicContentSize.width, dark.intrinsicContentSize.width)
        #expect(abs(light.bounds.width - pairedWidth) < 0.5)
        #expect(abs(dark.bounds.width - pairedWidth) < 0.5)
        window.setContentSize(window.contentMinSize)
        content.layoutSubtreeIfNeeded()
        let selectors = findAllDescendants(of: NSPopUpButton.self, in: content)
        let visible = selectors.filter { !$0.isHiddenOrHasHiddenAncestor }
        let mode: NSPopUpButton = try control("appearanceModePopUp", in: content)
        #expect(Set(visible) == Set([mode, light, dark]))
        let paneStyle: NSPopUpButton = try control("paneStylePopUp", in: content)
        #expect(paneStyle.itemArray.compactMap { $0.representedObject as? String } == ["comfortable", "compact"])
        let visibility: NSPopUpButton = try control("toolbarVisibility", in: content)
        let position: NSPopUpButton = try control("toolbarPosition", in: content)
        #expect(visibility.itemArray.compactMap { $0.representedObject as? String } == PDFToolbarOptions.Visibility.allCases.map(\.rawValue))
        #expect(position.itemArray.compactMap { $0.representedObject as? String } == PDFToolbarOptions.Edge.allCases.map(\.rawValue))
        #expect(visibility.selectedItem?.representedObject as? String == "automatic")
        #expect(position.selectedItem?.representedObject as? String == "bottom")
        #expect(selectors.allSatisfy { $0 is SettingsPopUpButton && !$0.isBordered })
        for selector in [light, dark] {
            selector.selectItem(at: 0)
            #expect(abs(selector.bounds.width - pairedWidth) < 0.5,
                    "Preset selectors should keep their fitted width as the window and selection change.")
        }
        let heading: NSTextField = try control("settingsPageTitle", in: content)
        let leadingEdge = heading.convert(heading.bounds, to: content).minX
        for identifier in [
            "lightThemePopUp", "darkThemePopUp", "lightPageBackground", "lightWindowBackground",
            "darkPageBackground", "darkWindowBackground", "resetLightBackground", "resetDarkBackground",
        ] {
            let view: NSControl = try control(identifier, in: content)
            let frame = view.convert(view.bounds, to: content)
            #expect(!view.isHiddenOrHasHiddenAncestor, "Control is hidden: \(identifier)")
            #expect(frame.width > 0, "Control has no width: \(identifier)")
            #expect(frame.minX >= leadingEdge, "Control overlaps the sidebar: \(identifier)")
            #expect(frame.maxX <= content.bounds.maxX, "Control crosses the trailing edge: \(identifier)")
        }
    }

    @Test
    func settingsThemeSampleAndHeadingOpenTheirOwnPresetMenu() throws {
        _ = NSApplication.shared
        let light = RecordingThemePopUpButton()
        let dark = RecordingThemePopUpButton()
        let appearance = SettingsAppearanceView(mode: NSPopUpButton(), lightPreset: light, darkPreset: dark,
                                                lightColors: NSView(), darkColors: NSView())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try #require(window.contentView)
        let parent = try #require(root.superview)
        appearance.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(appearance)
        NSLayoutConstraint.activate([
            appearance.topAnchor.constraint(equalTo: root.topAnchor),
            appearance.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            appearance.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        window.layoutIfNeeded()
        root.layoutSubtreeIfNeeded()
        for (style, menu) in [("light", light), ("dark", dark)] {
            for (index, prefix) in ["themePreview", "themeHeading"].enumerated() {
                let target = try #require(findView(identifier: "\(prefix).\(style)", in: root))
                if prefix == "themePreview" {
                    #expect(abs(target.bounds.height - target.bounds.width * 2 / 3) < 1)
                }
                let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
                let hit = try #require(root.hitTest(parent.convert(point, from: nil)))
                #expect(hit === target)
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                        eventNumber: index, clickCount: 1, pressure: 1))
                }
                hit.mouseDown(with: try event(.leftMouseDown))
                #expect(menu.openCount == index)
                hit.mouseUp(with: try event(.leftMouseUp))
                #expect(menu.openCount == index + 1)
            }
        }
    }

    @Test
    func settingsActionsKeepBackgroundsAcrossThemeChangesAndResetEachAppearance() throws {
        _ = NSApplication.shared
        var configuration = AppConfiguration.default
        var publications = 0
        var controller: SettingsWindowController!
        controller = SettingsWindowController(configuration: configuration) { updated in
            configuration = updated
            publications += 1
            controller.sync(configuration: updated)
        }
        defer {
            controller.close()
            controller = nil
        }
        controller.selectPage(.appearance)
        let content = try #require(controller.window?.contentView)
        let lightPage: NSColorWell = try control("lightPageBackground", in: content)
        let lightWindow: NSColorWell = try control("lightWindowBackground", in: content)
        let darkPage: NSColorWell = try control("darkPageBackground", in: content)
        let darkWindow: NSColorWell = try control("darkWindowBackground", in: content)
        let resetLight: NSButton = try control("resetLightBackground", in: content)
        let resetDark: NSButton = try control("resetDarkBackground", in: content)
        #expect(resetLight.isEnabled == false)
        #expect(resetDark.isEnabled == false)

        lightPage.color = NSColor(srgbRed: 1, green: 0.8, blue: 0.6, alpha: 1)
        try sendAction(lightPage)
        #expect(configuration.appearance.lightBackground.page?.hexString == "#ffcc99")
        #expect(configuration.appearance.lightBackground.window == nil)
        #expect(configuration.appearance.darkBackground == ThemeBackgroundOverrides())
        #expect(resetLight.isEnabled)
        #expect(resetDark.isEnabled == false)

        lightWindow.color = NSColor(srgbRed: 0.8, green: 0.8, blue: 1, alpha: 1)
        try sendAction(lightWindow)
        darkPage.color = NSColor(srgbRed: 0.2, green: 0.2, blue: 0.4, alpha: 1)
        try sendAction(darkPage)
        darkWindow.color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.2, alpha: 1)
        try sendAction(darkWindow)
        #expect(configuration.appearance.lightBackground.window?.hexString == "#ccccff")
        #expect(configuration.appearance.darkBackground.page?.hexString == "#333366")
        #expect(configuration.appearance.darkBackground.window?.hexString == "#336633")
        let lightBackground = configuration.appearance.lightBackground
        let darkBackground = configuration.appearance.darkBackground

        let lightThemes: NSPopUpButton = try control("lightThemePopUp", in: content)
        try select(LightTheme.everforest.rawValue, in: lightThemes)
        let darkThemes: NSPopUpButton = try control("darkThemePopUp", in: content)
        try select(DarkTheme.catppuccin.rawValue, in: darkThemes)
        #expect(configuration.appearance.lightTheme == .everforest)
        #expect(configuration.appearance.darkTheme == .catppuccin)
        #expect(configuration.appearance.lightBackground == lightBackground)
        #expect(configuration.appearance.darkBackground == darkBackground)
        #expect(ThemeHexColor(color: lightPage.color) == lightBackground.page)
        #expect(ThemeHexColor(color: darkWindow.color) == darkBackground.window)

        let defaults = ThemeRegistry.snapshot(for: ThemeSelection(light: .everforest, dark: .catppuccin))
        let lightAppearance = try #require(NSAppearance(named: .aqua))
        let darkAppearance = try #require(NSAppearance(named: .darkAqua))

        try sendAction(resetLight)
        #expect(configuration.appearance.lightBackground == ThemeBackgroundOverrides())
        #expect(configuration.appearance.darkBackground == darkBackground)
        #expect(configuration.appearance.lightTheme == .everforest)
        #expect(resetLight.isEnabled == false)
        #expect(resetDark.isEnabled)
        #expect(ThemeHexColor(color: lightPage.color) == ThemeHexColor(
            color: defaults.light.color(for: .pageBackground, appearance: lightAppearance)
        ))
        #expect(ThemeHexColor(color: lightWindow.color) == ThemeHexColor(
            color: defaults.light.color(for: .readerBackdrop, appearance: lightAppearance)
        ))
        #expect(ThemeHexColor(color: darkPage.color) == darkBackground.page)
        #expect(ThemeHexColor(color: darkWindow.color) == darkBackground.window)

        try sendAction(resetDark)
        #expect(configuration.appearance.darkBackground == ThemeBackgroundOverrides())
        #expect(configuration.appearance.darkTheme == .catppuccin)
        #expect(resetDark.isEnabled == false)
        #expect(ThemeHexColor(color: darkPage.color) == ThemeHexColor(
            color: defaults.dark.color(for: .pageBackground, appearance: darkAppearance)
        ))
        #expect(ThemeHexColor(color: darkWindow.color) == ThemeHexColor(
            color: defaults.dark.color(for: .readerBackdrop, appearance: darkAppearance)
        ))
        #expect(publications == 8)
    }

    @Test
    func settingsChromeAndAnActiveFieldEditorFollowLiveThemeChanges() throws {
        _ = NSApplication.shared
        let manager = ThemeManager.shared
        let priorSelection = manager.selection
        defer {
            manager.apply(light: priorSelection.light, dark: priorSelection.dark,
                          lightBackground: priorSelection.lightBackground, darkBackground: priorSelection.darkBackground)
        }

        var configuration = AppConfiguration.default
        var publications = 0
        let controller = SettingsWindowController(configuration: configuration) { _ in publications += 1 }
        defer { controller.close() }
        controller.selectPage(.layout)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        window.layoutIfNeeded()

        let heading: NSTextField = try control("settingsPageTitle", in: content)
        let field: NSTextField = try control("leftSidebarWidthField", in: content)
        let displayField: NSTextField = try control("rightSidebarWidthField", in: content)
        let selected: NSButton = try control("settingsNav.layout", in: content)
        let unselected: NSButton = try control("settingsNav.general", in: content)
        let divider = try #require(findView(identifier: "settingsDivider", in: content))
        let stepper = try #require(findAllDescendants(of: NSStepper.self, in: content).first)

        func applyAndCheck(_ mode: AppearanceMode, _ selection: ThemeSelection) throws {
            // Follow the configuration update path with the existing settings window open.
            configuration.appearance.mode = mode
            configuration.appearance.lightTheme = selection.light
            configuration.appearance.darkTheme = selection.dark
            configuration.appearance.lightBackground = selection.lightBackground
            configuration.appearance.darkBackground = selection.darkBackground
            manager.apply(light: selection.light, dark: selection.dark,
                          lightBackground: selection.lightBackground, darkBackground: selection.darkBackground)
            window.appearance = mode.appAppearance
            controller.refreshChromeColors()
            controller.sync(configuration: configuration)

            let appearance = content.effectiveAppearance
            #expect(appearance.bestMatch(from: [.aqua, .darkAqua]) == mode.appAppearance?.name)
            let descriptor = ThemeRegistry.snapshot(for: selection).descriptor(for: appearance)
            let rootBackground = try #require(content.layer?.backgroundColor)
            let dividerColor = try #require(divider.layer?.backgroundColor)
            let rowBackground = try #require(selected.layer?.backgroundColor)
            func expectColor(_ actual: NSColor?, _ role: ThemeColorRole) {
                let expected = descriptor.color(for: role, appearance: appearance)
                appearance.performAsCurrentDrawingAppearance {
                    #expect(actual?.usingColorSpace(.sRGB) == expected.usingColorSpace(.sRGB))
                }
            }
            expectColor(window.backgroundColor, .splitBackground)
            expectColor(NSColor(cgColor: rootBackground), .splitBackground)
            expectColor(NSColor(cgColor: dividerColor), .chromeDivider)
            expectColor(heading.textColor, .primaryText)
            let search: NSSearchField = try control("shortcutSearchField", in: content)
            try expectReadable(try #require(search.textColor), on: try #require(search.backgroundColor))
            let surface = try #require(ThemeHexColor(color: window.backgroundColor)).components
            let nativeAppearance: NSAppearance.Name = surface.luminance <= 0.179 ? .darkAqua : .aqua
            #expect(stepper.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == nativeAppearance)
            #expect(rowBackground != unselected.layer?.backgroundColor)
            let sidebar = descriptor.color(for: .readerBackdrop, appearance: appearance)
            for (button, surface) in [(selected, try #require(NSColor(cgColor: rowBackground))), (unselected, sidebar)] {
                let color = try #require(button.contentTintColor)
                try #require(button.attributedTitle.length > 0)
                #expect(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == color)
                try expectReadable(color, on: surface)
            }

            let text = try #require(displayField.textColor)
            let background = try #require(displayField.backgroundColor)
            appearance.performAsCurrentDrawingAppearance {
                let primary = descriptor.color(for: .primaryText, appearance: appearance).usingColorSpace(.sRGB)
                let expectedBackground = primary.flatMap {
                    window.backgroundColor.blended(withFraction: 0.05, of: $0.withAlphaComponent(1))
                }
                #expect(background.usingColorSpace(.sRGB) == expectedBackground?.usingColorSpace(.sRGB))
            }
            try expectReadable(text, on: background)

            if let editor = field.currentEditor() as? NSTextView {
                let selectionColor = try #require(editor.selectedTextAttributes[.backgroundColor] as? NSColor)
                let selectionText = try #require(editor.selectedTextAttributes[.foregroundColor] as? NSColor)
                #expect(editor.textColor?.usingColorSpace(.sRGB) == text.usingColorSpace(.sRGB))
                #expect(editor.insertionPointColor.usingColorSpace(.sRGB) == text.usingColorSpace(.sRGB))
                #expect(editor.backgroundColor.usingColorSpace(.sRGB) == background.usingColorSpace(.sRGB))
                #expect(selectionColor.usingColorSpace(.sRGB) != background.usingColorSpace(.sRGB))
                try expectReadable(selectionText, on: selectionColor)
            }
        }

        try applyAndCheck(.light, .default)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(editor.textColor == field.textColor)
        #expect(editor.insertionPointColor == field.textColor)
        editor.selectAll(nil)
        editor.insertText("245", replacementRange: editor.selectedRange())
        let selectionRange = NSRange(location: 1, length: 1)
        editor.setSelectedRange(selectionRange)

        let lightBackground = ThemeBackgroundOverrides(window: ThemeHexColor(hex: "#ddecfa"))
        let darkBackground = ThemeBackgroundOverrides(window: ThemeHexColor(hex: "#243350"))
        let overrides = [
            ThemeSelection(light: .rosePineDawn, dark: .rosePineMoon,
                           lightBackground: lightBackground, darkBackground: darkBackground),
            ThemeSelection(light: .rosePineDawn, dark: .rosePineMoon,
                           lightBackground: darkBackground, darkBackground: lightBackground),
        ]
        let lightThemes = LightTheme.allCases.map { ThemeSelection(light: $0, dark: .rosePineMoon) }
        let darkThemes = DarkTheme.allCases.map { ThemeSelection(light: .rosePineDawn, dark: $0) }
        for (mode, themes) in [(AppearanceMode.light, lightThemes + overrides), (.dark, darkThemes + overrides)] {
            for theme in themes {
                try applyAndCheck(mode, theme)
                #expect(window.firstResponder === editor)
                #expect(field.currentEditor() === editor)
                #expect(editor.string == "245")
                #expect(editor.selectedRange() == selectionRange)
            }
        }
        #expect(publications == 0)
    }

    private var backgroundKeys: [String] {
        ["light_page_background", "light_window_background", "dark_page_background", "dark_window_background"]
    }

    private func expectReadable(_ foreground: NSColor, on background: NSColor) throws {
        let foregroundLuminance = try #require(ThemeHexColor(color: foreground)).components.luminance
        let backgroundLuminance = try #require(ThemeHexColor(color: background)).components.luminance
        let contrast = (max(foregroundLuminance, backgroundLuminance) + 0.05)
            / (min(foregroundLuminance, backgroundLuminance) + 0.05)
        #expect(contrast >= 4.45)
    }

    private func control<T: NSControl>(_ identifier: String, in root: NSView) throws -> T {
        try #require(findView(identifier: identifier, in: root) as? T)
    }

    private func sendAction(_ control: NSControl) throws {
        let action = try #require(control.action)
        let target = try #require(control.target)
        #expect(control.sendAction(action, to: target))
    }

    private func select(_ rawValue: String, in popUp: NSPopUpButton) throws {
        let item = try #require(popUp.itemArray.first { ($0.representedObject as? String) == rawValue })
        popUp.select(item)
        try sendAction(popUp)
    }
}

private final class RecordingThemePopUpButton: NSPopUpButton {
    private(set) var openCount = 0

    override func performClick(_ sender: Any?) {
        openCount += 1
    }
}
