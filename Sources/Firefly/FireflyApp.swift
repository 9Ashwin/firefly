import AppKit
import FireflyCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        QuotaStore.shared.startIfNeeded()
        UpdateManager.shared.scheduleSilentStartupCheck()
    }
}

@main
struct FireflyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let store = QuotaStore.shared
    private let updater = UpdateManager.shared
    private let menuBarIcon = MenuBarIconRenderer.render()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store, updater: updater)
        } label: {
            Image(nsImage: menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }
}
