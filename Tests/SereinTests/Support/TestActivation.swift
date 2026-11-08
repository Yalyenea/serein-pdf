import AppKit

@MainActor
enum TestActivation {
    // Test processes are never handed activation by another app, so the cooperative
    // NSApp.activate() leaves them in the background and their windows cannot become key.
    static func forceFrontmost() { NSApp.activate(ignoringOtherApps: true) }
}
