import AppKit
import XCTest
@testable import Serein

@MainActor
final class LocalizationTests: XCTestCase {
    func testLanguageMenuRefreshesOpenWindowsAndPersistsWithoutRelaunch() throws {
        try withTemporaryConfigRoot(self) { root in
            let app = NSApplication.shared
            let oldMenu = app.mainMenu
            let oldWindowsMenu = app.windowsMenu
            let oldAppearance = app.appearance
            let theme = ThemeManager.shared.selection
            L10n.configure(.english)
            var config = AppConfiguration.default
            config.language = .english
            let file = try AppConfigurationStore(fileURL: root.appendingPathComponent("config.toml"))
            try file.save(config)
            let store = makeIsolatedDocumentStore(appConfiguration: config)
            let blank = store.newBlankTab()
            _ = try store.open(documentAt: TestPDFFixtures.makeLabeledPDF(named: "test-language"))
            let main = MainWindowController(documentStore: store)
            let other = MainWindowController(documentStore: store, windowID: store.createWindow())
            let delegate = AppDelegate()
            defer {
                NotificationCenter.default.removeObserver(delegate)
                main.close()
                other.close()
                app.mainMenu = oldMenu
                app.windowsMenu = oldWindowsMenu
                app.appearance = oldAppearance
                ThemeManager.shared.apply(light: theme.light, dark: theme.dark,
                                          lightBackground: theme.lightBackground, darkBackground: theme.darkBackground)
                L10n.configure(.english)
            }
            delegate.installMenuForTesting(documentStore: store, controllers: [main, other], configStore: file)
            main.showWindow(nil)
            main.showFindBar()
            let split = try XCTUnwrap(main.window?.contentViewController as? SplitViewController)
            let pdf = split.readerViewController.pdfView
            let page = try XCTUnwrap(pdf.currentPage)
            let filter = try XCTUnwrap(findView(identifier: "outlineFilterField", in: split.view) as? NSSearchField)
            filter.stringValue = "Methods"
            let find = try XCTUnwrap(findDescendant(of: FindBarView.self, in: split.view))
            let scope = try XCTUnwrap(findAllDescendants(of: NSSegmentedControl.self, in: find).first { $0.label(forSegment: 0) == "This Document" })
            let item = try XCTUnwrap(app.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == "," })
            XCTAssertTrue(app.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
            let settings = try XCTUnwrap(app.windows.first { $0.windowController is SettingsWindowController && $0.isVisible })
            defer { settings.close() }
            let frame = settings.frame
            for language in [AppLanguage.chinese, .english, .automatic] {
                let control = try XCTUnwrap(findView(identifier: "languagePopUp", in: XCTUnwrap(settings.contentView)) as? NSPopUpButton)
                let choice = try XCTUnwrap(control.itemArray.first { $0.representedObject as? String == language.rawValue })
                control.select(choice)
                XCTAssertTrue(control.sendAction(control.action, to: control.target))
                settings.layoutIfNeeded()
                let zh = language.resolved(preferredLanguages: Locale.preferredLanguages) == .chinese
                XCTAssertEqual(try file.load().language, language)
                XCTAssertEqual(settings.title, zh ? "设置" : "Settings")
                XCTAssertEqual(settings.frame, frame)
                let header = try XCTUnwrap(findView(identifier: "settingsPageTitle", in: XCTUnwrap(settings.contentView)) as? NSTextField)
                XCTAssertEqual(header.stringValue, zh ? "通用" : "General")
                XCTAssertNotNil(app.mainMenu?.item(withTitle: zh ? "文件" : "File"))
                XCTAssertNotNil(app.mainMenu?.item(withTitle: zh ? "最近" : "Recent"))
                XCTAssertEqual(documentSidebarButton(in: other.window)?.toolTip, zh ? "隐藏文档侧栏" : "Hide Document Sidebar")
                let chrome = try XCTUnwrap(titlebarChromeView(in: main.window))
                let right = try XCTUnwrap(findView(identifier: "toggleRightSidebar", in: chrome) as? NSButton)
                XCTAssertEqual(right.toolTip, zh ? "隐藏导航栏" : "Hide Navigator")
                XCTAssertEqual(store.session(for: blank.id)?.title, zh ? "未命名" : "Untitled")
                XCTAssertEqual(filter.placeholderAttributedString?.string, zh ? "筛选标题" : "Filter headings")
                XCTAssertEqual(filter.stringValue, "Methods")
                XCTAssertEqual(scope.label(forSegment: 0), zh ? "当前文档" : "This Document")
                XCTAssertTrue(pdf.currentPage === page)
            }
        }
    }

    func testAutomaticLanguageUsesSystemPreferenceAndExplicitChoiceWins() {
        XCTAssertEqual(AppLanguage.automatic.resolved(preferredLanguages: ["zh-Hans-CN", "en"]), .chinese)
        XCTAssertEqual(AppLanguage.automatic.resolved(preferredLanguages: ["zh-Hant-TW"]), .chinese)
        XCTAssertEqual(AppLanguage.automatic.resolved(preferredLanguages: ["en-US", "zh"]), .english)
        XCTAssertEqual(AppLanguage.automatic.resolved(preferredLanguages: ["fr-FR"]), .english)
        XCTAssertEqual(AppLanguage.automatic.resolved(preferredLanguages: []), .english)
        XCTAssertEqual(AppLanguage.english.resolved(preferredLanguages: ["zh"]), .english)
        XCTAssertEqual(AppLanguage.chinese.resolved(preferredLanguages: ["en"]), .chinese)
    }

    func testLanguageConfigurationRoundTripAndInvalidValue() throws {
        for language in AppLanguage.allCases {
            var configuration = AppConfiguration.default
            configuration.language = language
            XCTAssertEqual(try AppConfigurationParser().parse(AppConfigurationFile.render(configuration)), configuration)
        }
        XCTAssertEqual(try AppConfigurationParser().parse("[appearance]\nmode = \"system\"").language, .automatic)
        XCTAssertThrowsError(try AppConfigurationParser().parse("[appearance]\nlanguage = \"fr\""))
    }

    func testSettingsOffersPersistedLanguageChoiceInBothLanguages() throws {
        defer { L10n.configure(.english) }
        let pageTitles: [(SettingsPage, String, String)] = [
            (.general, "General", "通用"),
            (.appearance, "Appearance", "外观"),
            (.reading, "Reading", "阅读"),
            (.layout, "Layout", "布局"),
            (.tools, "Tools & Menus", "工具与菜单"),
            (.library, "Library", "资料库"),
            (.shortcuts, "Shortcuts", "快捷键"),
        ]
        for language in [AppLanguage.english, .chinese] {
            L10n.configure(language)
            var configuration = AppConfiguration.default
            configuration.language = language
            var saved: AppConfiguration?
            let controller = SettingsWindowController(configuration: configuration) { saved = $0 }
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            controller.showWindow(nil)
            window.displayIfNeeded()
            XCTAssertEqual(window.title, language == .chinese ? "设置" : "Settings")
            let content = try XCTUnwrap(window.contentView)
            for (page, english, chinese) in pageTitles {
                controller.selectPage(page)
                let title = language == .chinese ? chinese : english
                let headings = findAllDescendants(of: NSTextField.self, in: content).filter {
                    $0.identifier?.rawValue == "settingsPageTitle" && !$0.isHiddenOrHasHiddenAncestor
                }
                XCTAssertEqual(headings.map(\.stringValue), [title])
                let button = try XCTUnwrap(findView(identifier: "settingsNav.\(page)", in: content) as? NSButton)
                XCTAssertEqual(button.attributedTitle.string, title)
            }

            controller.selectPage(.reading)
            let autoLock = try XCTUnwrap(findView(identifier: "autoLockAfterFitTextWidthCheckbox", in: content) as? SettingsSwitch)
            XCTAssertFalse(autoLock.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(autoLock.accessibilityLabel(), language == .chinese
                ? "适合文本宽度后自动锁定" : "Auto lock after fit text width")
            controller.selectPage(.general)
            let control = try XCTUnwrap(findView(identifier: "languagePopUp", in: content) as? NSPopUpButton)
            XCTAssertEqual(control.itemTitles, [language == .chinese ? "自动" : "Automatic", "English", "中文"])
            XCTAssertEqual(control.selectedItem?.representedObject as? String, language.rawValue)
            control.selectItem(at: 0)
            _ = control.target?.perform(try XCTUnwrap(control.action), with: control)
            XCTAssertEqual(saved?.language, .automatic)
            if let directory = ProcessInfo.processInfo.environment["SEREIN_TRANSLATION_PREVIEW"],
               let view = window.contentView {
                view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("settings-\(language.rawValue).png"))
            }
        }
    }
}
