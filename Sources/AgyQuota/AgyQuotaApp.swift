import AppKit
import AgyQuotaCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        QuotaStore.shared.startIfNeeded()
    }
}

private struct MenuBarLabelView: View {
    let store: QuotaStore

    var body: some View {
        Image(
            nsImage: MenuBarIconRenderer.render(
                windows: store.snapshot?.menuBarWindows ?? [],
                mode: store.displayMode,
                isRefreshing: store.isRefreshing
            )
        )
    }
}

@main
struct AgyQuotaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let store = QuotaStore.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverView(store: store)
        } label: {
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
