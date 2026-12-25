import AppKit
import XCTest
@testable import Serein

@MainActor
final class SettingsNavigatorTests: XCTestCase {
    func testNavigatorControlsFollowTheReaderAndPreserveTheStackedPreference() throws {
        _ = NSApplication.shared
        let store = makeIsolatedDocumentStore()
        let first = MainWindowController(documentStore: store)
        let second = MainWindowController(documentStore: store, windowID: store.createWindow())
        let settings = SettingsWindowController(configuration: .default, documentStore: store) { _ in
            XCTFail("Window placement must not change global settings")
        }
        defer { settings.close(); first.close(); second.close() }
        settings.selectPage(.layout)
        let window = try XCTUnwrap(settings.window)
        window.setContentSize(window.contentMinSize)
        let root = try XCTUnwrap(window.contentView)
        let position = try XCTUnwrap(findView(identifier: "navigatorPositionPopUp", in: root) as? NSPopUpButton)
        let stacked = try XCTUnwrap(findView(identifier: "stackedSidebarsSwitch", in: root) as? SettingsSwitch)
        XCTAssertFalse(position.isEnabled)
        XCTAssertFalse(stacked.isEnabled)
        settings.followReaderWindow(first)
        window.layoutIfNeeded()
        let scroll = try XCTUnwrap(position.enclosingScrollView)
        XCTAssertLessThanOrEqual(try XCTUnwrap(scroll.documentView).bounds.height, scroll.contentSize.height + 1)
        XCTAssertEqual(position.selectedItem?.representedObject as? String, "right")
        position.select(try XCTUnwrap(position.itemArray.first { $0.representedObject as? String == "left" }))
        XCTAssertTrue(position.sendAction(position.action, to: position.target))
        XCTAssertTrue(stacked.activate())
        XCTAssertEqual(store.navigatorPosition(in: first.windowID), .left)
        XCTAssertTrue(store.stacksSidebars(in: first.windowID))

        store.setTabPresentationMode(.horizontalTitlebar, in: first.windowID)
        XCTAssertFalse(stacked.activate())
        XCTAssertEqual(stacked.state, .off)
        XCTAssertTrue(position.isEnabled)
        settings.followReaderWindow(second)
        XCTAssertEqual(position.selectedItem?.representedObject as? String, "right")
        XCTAssertTrue(stacked.isEnabled)
        XCTAssertEqual(stacked.state, .off)
        store.setTabPresentationMode(.verticalSidebar, in: first.windowID)
        XCTAssertEqual(stacked.state, .off)
        settings.followReaderWindow(first)
        XCTAssertEqual(stacked.state, .on)
        XCTAssertEqual(position.selectedItem?.representedObject as? String, "left")
        store.setNavigatorPosition(.right, in: first.windowID)
        XCTAssertEqual(position.selectedItem?.representedObject as? String, "right")
    }
}
