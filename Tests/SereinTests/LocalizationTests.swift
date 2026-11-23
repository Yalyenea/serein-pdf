import AppKit
import XCTest
@testable import Serein

@MainActor
final class LocalizationTests: XCTestCase {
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
