import AppKit
import Foundation
import Observation
import OSLog
import FireflyCore

private let logger = Logger(subsystem: "dev.ashwin.firefly", category: "quota")

public enum RefreshCadence: Int, CaseIterable, Identifiable, Sendable {
    case manual = 0
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .manual: return "手动"
        case .fiveMinutes: return "5 分钟"
        case .fifteenMinutes: return "15 分钟"
        case .thirtyMinutes: return "30 分钟"
        case .sixtyMinutes: return "60 分钟"
        }
    }

    public var shortLabel: String {
        switch self {
        case .manual: return "手动"
        case .fiveMinutes: return "5m"
        case .fifteenMinutes: return "15m"
        case .thirtyMinutes: return "30m"
        case .sixtyMinutes: return "60m"
        }
    }

    public var interval: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue * 60) : nil
    }
}

enum AgentTab: Hashable {
    case all
    case provider(AgentProvider)

    var title: String {
        switch self {
        case .all: return "全部"
        case .provider(let p): return p.shortTabName
        }
    }
}

@MainActor
@Observable
final class QuotaStore {
    static let shared = QuotaStore()

    private static let cadenceKey = "Firefly.refreshCadenceMinutes"
    private static let displayModeKey = "Firefly.displayMode"
    private static let pinnedGroupKey = "Firefly.pinnedGroupId"
    private static let collapsedIdsKey = "Firefly.collapsedIds"

    var installedProviders: [AgentProvider] = []
    var snapshot: MultiAgentSnapshot?
    var history: QuotaHistoryData
    var isRefreshing = false
    var providerErrors: [AgentProvider: String] = [:]
    var selectedTab: AgentTab = .all
    var now = Date()

    var displayMode: QuotaDisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: Self.displayModeKey)
        }
    }

    var cadence: RefreshCadence {
        didSet {
            UserDefaults.standard.set(cadence.rawValue, forKey: Self.cadenceKey)
            rescheduleAutoRefresh()
        }
    }

    var pinnedGroupId: String? {
        didSet {
            if let pinnedGroupId {
                UserDefaults.standard.set(pinnedGroupId, forKey: Self.pinnedGroupKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.pinnedGroupKey)
            }
        }
    }

    var collapsedIds: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(collapsedIds).sorted(), forKey: Self.collapsedIdsKey)
        }
    }

    private let persistence: QuotaPersistence
    private var refreshTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var hasStarted = false

    init(persistence: QuotaPersistence = QuotaPersistence()) {
        self.persistence = persistence
        self.snapshot = persistence.loadSnapshot()
        self.history = persistence.loadHistory()
        self.installedProviders = AgentCLIRunner.installedProviders()

        if let rawMode = UserDefaults.standard.string(forKey: Self.displayModeKey),
           let mode = QuotaDisplayMode(rawValue: rawMode) {
            self.displayMode = mode
        } else {
            self.displayMode = .remaining
        }

        if UserDefaults.standard.object(forKey: Self.cadenceKey) != nil,
           let stored = RefreshCadence(rawValue: UserDefaults.standard.integer(forKey: Self.cadenceKey)) {
            self.cadence = stored
        } else {
            self.cadence = .fifteenMinutes
        }

        self.pinnedGroupId = UserDefaults.standard.string(forKey: Self.pinnedGroupKey)
        let savedCollapsed = UserDefaults.standard.stringArray(forKey: Self.collapsedIdsKey) ?? []
        self.collapsedIds = Set(savedCollapsed)
    }

    var effectivePinnedGroupId: String? {
        guard let snapshot else { return pinnedGroupId }
        let groupsWithWindows = snapshot.allGroups.filter { !$0.windows.isEmpty }
        if let pinnedGroupId, groupsWithWindows.contains(where: { $0.id == pinnedGroupId.lowercased() }) {
            return pinnedGroupId.lowercased()
        }
        return snapshot.menuBarWindows(pinnedGroupId: nil).first.map {
            "\($0.provider.rawValue)|\($0.group.lowercased())"
        }
    }

    var activeMenuBarWindows: [QuotaWindow] {
        snapshot?.menuBarWindows(pinnedGroupId: pinnedGroupId) ?? []
    }

    var visibleProviders: [ProviderQuotaSnapshot] {
        let all = snapshot?.providers ?? []
        switch selectedTab {
        case .all:
            return all
        case .provider(let target):
            return all.filter { $0.provider == target }
        }
    }

    var availableTabs: [AgentTab] {
        let providers = installedProviders.isEmpty ? (snapshot?.providers.map(\.provider) ?? []) : installedProviders
        guard providers.count > 1 else { return [] }
        return [.all] + providers.map { .provider($0) }
    }

    func isCollapsed(_ id: String) -> Bool {
        collapsedIds.contains(id)
    }

    func toggleCollapse(_ id: String) {
        if collapsedIds.contains(id) {
            collapsedIds.remove(id)
        } else {
            collapsedIds.insert(id)
        }
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        startClockTicker()
        rescheduleAutoRefresh()
        observeSystemWake()

        let shouldInitialFetch: Bool
        if let snapshot {
            let missingAgyAccount = snapshot.providers.contains { $0.provider == .antigravity && $0.account == nil }
            shouldInitialFetch = missingAgyAccount || Date().timeIntervalSince(snapshot.fetchedAt) >= 120
        } else {
            shouldInitialFetch = true
        }
        if shouldInitialFetch {
            Task { await refresh(force: true) }
        }
    }

    /// Concurrently refreshes all installed CLIs (`agy`, `codex`, `claude`) with per-provider `keepLast` cache.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }

        if !force, let fetchedAt = snapshot?.fetchedAt, Date().timeIntervalSince(fetchedAt) < 45 {
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }

        let detected = AgentCLIRunner.installedProviders()
        installedProviders = detected
        logger.info("Refreshing installed providers: \(detected.map(\.cliName).joined(separator: ","), privacy: .public)")

        guard !detected.isEmpty else { return }

        let existingByProvider = Dictionary(
            uniqueKeysWithValues: (snapshot?.providers ?? []).map { ($0.provider, $0) }
        )

        var fetchedResults: [AgentProvider: Result<ProviderQuotaSnapshot, Error>] = [:]

        await withTaskGroup(of: (AgentProvider, Result<ProviderQuotaSnapshot, Error>).self) { group in
            for provider in detected {
                group.addTask {
                    do {
                        let snap = try await AgentCLIRunner.fetchQuota(for: provider)
                        return (provider, .success(snap))
                    } catch {
                        return (provider, .failure(error))
                    }
                }
            }

            for await (provider, result) in group {
                fetchedResults[provider] = result
            }
        }

        var updatedHistory = history
        var mergedProviders: [ProviderQuotaSnapshot] = []
        var nextErrors: [AgentProvider: String] = [:]
        let refreshTime = Date()

        for provider in detected {
            switch fetchedResults[provider] {
            case .success(let fresh):
                let sanitized = QuotaHistoryEngine.reconcileAndRecord(
                    providerSnapshot: fresh,
                    history: &updatedHistory
                )
                mergedProviders.append(sanitized)
                logger.info("Provider \(provider.cliName, privacy: .public) refreshed (\(sanitized.allWindows.count, privacy: .public) windows)")

            case .failure(let error):
                let msg = error.localizedDescription
                nextErrors[provider] = msg
                logger.error("Provider \(provider.cliName, privacy: .public) failed: \(msg, privacy: .public)")
                if let cached = existingByProvider[provider] {
                    // keepLast: keep last good reading visible on transient failure
                    mergedProviders.append(cached)
                } else {
                    mergedProviders.append(
                        ProviderQuotaSnapshot(
                            provider: provider,
                            fetchedAt: refreshTime,
                            groups: [],
                            errorMessage: msg
                        )
                    )
                }

            case .none:
                break
            }
        }

        let nextSnapshot = MultiAgentSnapshot(fetchedAt: refreshTime, providers: mergedProviders)
        snapshot = nextSnapshot
        history = updatedHistory
        providerErrors = nextErrors
        now = refreshTime

        persistence.saveSnapshot(nextSnapshot)
        persistence.saveHistory(updatedHistory)
    }

    func cyclePoints(for window: QuotaWindow, account: String? = nil) -> [QuotaPoint] {
        let resolvedAccount = account ?? snapshot?.providers.first(where: { $0.provider == window.provider })?.account
        return QuotaHistoryEngine.currentCyclePoints(for: window, account: resolvedAccount, in: history)
    }

    private func rescheduleAutoRefresh() {
        refreshTask?.cancel()
        refreshTask = nil

        guard let interval = cadence.interval else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { break }
                await self.refresh(force: false)
            }
        }
    }

    private func startClockTicker() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { break }
                self.now = Date()
            }
        }
    }

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let interval = self.cadence.interval else { return }
                let stale = self.snapshot.map { Date().timeIntervalSince($0.fetchedAt) >= interval } ?? true
                if stale {
                    await self.refresh(force: false)
                }
            }
        }
    }
}
