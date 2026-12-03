import AppKit
import FireflyCore
import SwiftUI

@MainActor
enum PreviewRenderer {
    static func renderAll(to outputDir: String) throws {
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: 1_796_024_400) // fixed timestamp for deterministic previews
        let sample = makeSampleState(now: now)

        try renderSnapshot(
            store: sample.store,
            updater: sample.updater,
            scheme: .light,
            to: dirURL.appendingPathComponent("preview-light.png")
        )
        try renderSnapshot(
            store: sample.store,
            updater: sample.updater,
            scheme: .dark,
            to: dirURL.appendingPathComponent("preview-dark.png")
        )
        print("Rendered preview screenshots to \(dirURL.path)")
    }

    private static func makeSampleState(now: Date) -> (store: QuotaStore, updater: UpdateManager) {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("firefly-preview-\(UUID().uuidString)")
        let store = QuotaStore(persistence: QuotaPersistence(directoryURL: tmpDir))
        store.installedProviders = [.antigravity, .codex, .claudeCode]
        store.now = now
        store.displayMode = .remaining
        store.cadence = .fifteenMinutes
        store.selectedTab = .all
        store.collapsedIds = []

        let agy5hReset = now.addingTimeInterval(3 * 3600 + 25 * 60)
        let agy7dReset = now.addingTimeInterval(4 * 24 * 3600 + 10 * 3600)
        let claude5hReset = now.addingTimeInterval(4 * 3600 + 12 * 60)
        let claude7dReset = now.addingTimeInterval(5 * 24 * 3600 + 6 * 3600)
        let codexMonthReset = now.addingTimeInterval(22 * 24 * 3600 + 8 * 3600)

        let agyGemini5h = QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Five Hour", kind: .fiveHour, remainingPercent: 86, resetsAt: agy5hReset, resetRaw: "")
        let agyGemini7d = QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 52, resetsAt: agy7dReset, resetRaw: "")
        let agyClaude5h = QuotaWindow(provider: .antigravity, group: "Claude and GPT models", rawLabel: "Five Hour", kind: .fiveHour, remainingPercent: 94, resetsAt: claude5hReset, resetRaw: "")
        let agyClaude7d = QuotaWindow(provider: .antigravity, group: "Claude and GPT models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 97, resetsAt: claude7dReset, resetRaw: "")

        let codexMonth = QuotaWindow(provider: .codex, group: "Codex", rawLabel: "Monthly", kind: .monthly, remainingPercent: 84, resetsAt: codexMonthReset, resetRaw: "")

        let claude5h = QuotaWindow(provider: .claudeCode, group: "Claude Code", rawLabel: "Current session", kind: .fiveHour, remainingPercent: 78, resetsAt: claude5hReset, resetRaw: "")
        let claude7d = QuotaWindow(provider: .claudeCode, group: "Claude Code", rawLabel: "Current week", kind: .weekly, remainingPercent: 68, resetsAt: claude7dReset, resetRaw: "")

        let agySnap = ProviderQuotaSnapshot(
            provider: .antigravity,
            fetchedAt: now,
            account: "alex@example.com",
            groups: [
                QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [agyGemini5h, agyGemini7d]),
                QuotaGroup(provider: .antigravity, name: "Claude and GPT models", windows: [agyClaude5h, agyClaude7d])
            ]
        )
        let codexSnap = ProviderQuotaSnapshot(
            provider: .codex,
            fetchedAt: now,
            account: "alex@example.com",
            plan: "Pro 100",
            groups: [
                QuotaGroup(provider: .codex, name: "Codex", subtitle: "alex@example.com", plan: "Pro 100", windows: [codexMonth])
            ]
        )
        let claudeSnap = ProviderQuotaSnapshot(
            provider: .claudeCode,
            fetchedAt: now,
            plan: "Max",
            groups: [
                QuotaGroup(provider: .claudeCode, name: "Claude Code", plan: "Max", windows: [claude5h, claude7d])
            ]
        )

        store.snapshot = MultiAgentSnapshot(fetchedAt: now, providers: [agySnap, codexSnap, claudeSnap])

        // Populate realistic burn-down curves for Gemini 7d and Codex Monthly
        var history = QuotaHistoryData()
        if let gStart = agyGemini7d.startsAt {
            let key = QuotaHistoryEngine.seriesKey(for: agyGemini7d, account: agySnap.account)
            history.series[key] = [
                QuotaPoint(at: gStart.addingTimeInterval(6 * 3600), left: 96, start: gStart, resetsAt: agy7dReset),
                QuotaPoint(at: gStart.addingTimeInterval(22 * 3600), left: 82, start: gStart, resetsAt: agy7dReset),
                QuotaPoint(at: gStart.addingTimeInterval(40 * 3600), left: 66, start: gStart, resetsAt: agy7dReset),
                QuotaPoint(at: now, left: 52, start: gStart, resetsAt: agy7dReset)
            ]
        }
        if let cStart = codexMonth.startsAt {
            let key = QuotaHistoryEngine.seriesKey(for: codexMonth, account: codexSnap.account)
            history.series[key] = [
                QuotaPoint(at: cStart.addingTimeInterval(2 * 24 * 3600), left: 97, start: cStart, resetsAt: codexMonthReset),
                QuotaPoint(at: cStart.addingTimeInterval(5 * 24 * 3600), left: 91, start: cStart, resetsAt: codexMonthReset),
                QuotaPoint(at: now, left: 84, start: cStart, resetsAt: codexMonthReset)
            ]
        }
        store.history = history
        // Collapse Claude & GPT sub-group to demonstrate clean folding
        store.collapsedIds = ["group:antigravity|claude and gpt models"]

        let updater = UpdateManager()
        updater.status = .idle
        return (store, updater)
    }

    private static func renderSnapshot(
        store: QuotaStore,
        updater: UpdateManager,
        scheme: ColorScheme,
        to url: URL
    ) throws {
        // Load real app-icon.png so the header displays the crisp Firefly emblem even when run as a bare CLI
        if let iconImage = loadRepoIcon() {
            NSApp.applicationIconImage = iconImage
        }

        let backdropGradient = scheme == .dark
            ? LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.10, blue: 0.18),
                    Color(red: 0.14, green: 0.11, blue: 0.24),
                    Color(red: 0.09, green: 0.14, blue: 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            : LinearGradient(
                colors: [
                    Color(red: 0.86, green: 0.91, blue: 0.98),
                    Color(red: 0.91, green: 0.89, blue: 0.97),
                    Color(red: 0.85, green: 0.93, blue: 0.94)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

        let size = NSSize(width: 412, height: 532)
        let previewScene = ZStack {
            backdropGradient

            PopoverView(store: store, updater: updater)
                .background(scheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.13) : Color(red: 0.96, green: 0.96, blue: 0.97))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.18), radius: 22, y: 10)
                .padding(28)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, scheme)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.isOpaque = false
        window.backgroundColor = .clear

        let hosting = NSHostingView(rootView: previewScene)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = window.appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hosting.layoutSubtreeIfNeeded()

        let scale = 2
        let pixelW = Int(size.width) * scale
        let pixelH = Int(size.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "PreviewRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "PreviewRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try png.write(to: url, options: .atomic)
    }

    private static func loadRepoIcon() -> NSImage? {
        let cwd = FileManager.default.currentDirectoryPath
        let candidates = [
            "\(cwd)/assets/app-icon.png",
            "/Applications/Firefly.app/Contents/Resources/AppIcon.icns"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if let img = NSImage(contentsOfFile: path) {
                return img
            }
        }
        return nil
    }
}
