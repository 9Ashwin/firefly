import AppKit
import FireflyCore
import SwiftUI

/// Transparent hover tracking overlay attached directly to the macOS NSStatusBarButton.
private final class StatusHoverTrackingView: NSView {
    var onHoverEnter: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverEnter?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Never intercept clicks — let NSStatusBarButton handle clicking natively.
        nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hoverView: StatusHoverTrackingView?
    private var flutterTask: Task<Void, Never>?
    private var lastFlutterAt: Date = .distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMenuBarItem()
        QuotaStore.shared.startIfNeeded()
        UpdateManager.shared.scheduleSilentStartupCheck()
    }

    private func setupMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 356, height: 476)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: PopoverView(store: QuotaStore.shared, updater: UpdateManager.shared)
        )

        if let button = item.button {
            button.image = MenuBarIconRenderer.restImage
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = "Firefly · 多 Agent 额度监控"

            let tracker = StatusHoverTrackingView(frame: button.bounds)
            tracker.autoresizingMask = [.width, .height]
            tracker.onHoverEnter = { [weak self] in
                self?.triggerFlutter()
            }
            button.addSubview(tracker)
            self.hoverView = tracker
        }

        self.statusItem = item
        self.popover = pop
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        triggerFlutter(force: true)
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func triggerFlutter(force: Bool = false) {
        let now = Date()
        // Prevent rapid re-triggering while moving the mouse near the edge
        if !force && now.timeIntervalSince(lastFlutterAt) < 0.85 {
            return
        }
        guard flutterTask == nil else { return }
        lastFlutterAt = now

        flutterTask = Task { @MainActor [weak self] in
            defer { self?.flutterTask = nil }
            let frames = MenuBarIconRenderer.flutterFrames
            for frame in frames {
                guard !Task.isCancelled, let button = self?.statusItem?.button else { break }
                button.image = frame
                try? await Task.sleep(for: .milliseconds(30))
            }
            self?.statusItem?.button?.image = MenuBarIconRenderer.restImage
        }
    }
}

@main
struct FireflyMain {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-preview"), idx + 1 < args.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            do {
                try PreviewRenderer.renderAll(to: args[idx + 1])
                exit(0)
            } catch {
                fputs("Preview render error: \(error)\n", stderr)
                exit(1)
            }
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
