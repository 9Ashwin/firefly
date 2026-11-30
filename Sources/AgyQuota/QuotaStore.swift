import AppKit
import AgyQuotaCore
import CFNetwork
import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "dev.ashwin.agy-quota", category: "quota")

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

enum AgyRunnerError: Error, LocalizedError {
    case binaryNotFound
    case nonZeroExit(Int32, String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "未找到 agy 命令（已检查 ~/.local/bin、Homebrew 与 PATH）"
        case .nonZeroExit(let code, let detail):
            let msg = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return msg.isEmpty ? "agy 退出码 \(code)" : msg
        case .timedOut:
            return "agy 查询超时（已保留上次缓存）"
        }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private enum AgyCLIRunner {
    static func findBinary() -> String? {
        let fm = FileManager.default
        if let envOverride = ProcessInfo.processInfo.environment["AGY_BIN"],
           !envOverride.isEmpty,
           fm.isExecutableFile(atPath: envOverride) {
            return envOverride
        }

        let home = fm.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy"
        ]

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/agy")
            }
        }

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Reads macOS System Proxy settings so LaunchServices-launched `.app` instances
    /// forward the active system HTTP/HTTPS/SOCKS proxy to the `agy` subprocess.
    static func applySystemProxy(to env: inout [String: String]) {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return
        }

        func hasEnv(_ keys: [String]) -> Bool {
            keys.contains { !(env[$0] ?? "").isEmpty }
        }

        if !hasEnv(["HTTPS_PROXY", "https_proxy"]),
           let enabled = settings[kCFNetworkProxiesHTTPSEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = url
            env["https_proxy"] = url
        }

        if !hasEnv(["HTTP_PROXY", "http_proxy"]),
           let enabled = settings[kCFNetworkProxiesHTTPEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesHTTPPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTP_PROXY"] = url
            env["http_proxy"] = url
        }

        if !hasEnv(["ALL_PROXY", "all_proxy"]),
           let enabled = settings[kCFNetworkProxiesSOCKSEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesSOCKSPort as String] as? Int, port > 0 {
            let url = "socks5://\(host):\(port)"
            env["ALL_PROXY"] = url
            env["all_proxy"] = url
        }

        if !hasEnv(["NO_PROXY", "no_proxy"]),
           let exceptions = settings[kCFNetworkProxiesExceptionsList as String] as? [String],
           !exceptions.isEmpty {
            let joined = exceptions.filter { $0 != "<local>" }.joined(separator: ",")
            if !joined.isEmpty {
                env["NO_PROXY"] = joined
                env["no_proxy"] = joined
            }
        }
    }

    static func fetchUsageOutput(timeoutSeconds: TimeInterval = 25) async throws -> String {
        guard let binary = findBinary() else {
            throw AgyRunnerError.binaryNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = ["-p", "/usage", "--print-timeout", "20s"]
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
                env["NO_COLOR"] = "1"
                applySystemProxy(to: &env)
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let lock = NSLock()
                var didFinish = false
                var timedOut = false

                let timeoutItem = DispatchWorkItem {
                    lock.lock()
                    let shouldKill = !didFinish
                    if shouldKill { timedOut = true }
                    lock.unlock()
                    if shouldKill && process.isRunning {
                        process.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + timeoutSeconds,
                    execute: timeoutItem
                )

                do {
                    try process.run()
                } catch {
                    timeoutItem.cancel()
                    continuation.resume(throwing: error)
                    return
                }

                // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks.
                let group = DispatchGroup()
                let stdoutBox = LockedBox(Data())
                let stderrBox = LockedBox(Data())

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    stdoutBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()
                timeoutItem.cancel()

                lock.lock()
                didFinish = true
                let wasTimedOut = timedOut
                lock.unlock()

                if wasTimedOut {
                    continuation.resume(throwing: AgyRunnerError.timedOut)
                    return
                }

                let stdoutText = String(data: stdoutBox.get(), encoding: .utf8) ?? ""
                let stderrText = String(data: stderrBox.get(), encoding: .utf8) ?? ""

                if process.terminationStatus != 0 {
                    let detail = stderrText.isEmpty ? stdoutText : stderrText
                    continuation.resume(throwing: AgyRunnerError.nonZeroExit(process.terminationStatus, detail))
                    return
                }

                continuation.resume(returning: stdoutText)
            }
        }
    }
}

@MainActor
@Observable
final class QuotaStore {
    static let shared = QuotaStore()

    private static let cadenceKey = "AgyQuota.refreshCadenceMinutes"
    private static let displayModeKey = "AgyQuota.displayMode"

    var snapshot: QuotaSnapshot?
    var history: QuotaHistoryData
    var isRefreshing = false
    var lastError: String?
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

    private let persistence: QuotaPersistence
    private var refreshTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var hasStarted = false

    init(persistence: QuotaPersistence = QuotaPersistence()) {
        self.persistence = persistence
        self.snapshot = persistence.loadSnapshot()
        self.history = persistence.loadHistory()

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
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        startClockTicker()
        rescheduleAutoRefresh()
        observeSystemWake()

        // Fetch immediately if no cached snapshot exists or cached data is older than 2 minutes.
        let shouldInitialFetch: Bool
        if let fetchedAt = snapshot?.fetchedAt {
            shouldInitialFetch = Date().timeIntervalSince(fetchedAt) >= 120
        } else {
            shouldInitialFetch = true
        }
        if shouldInitialFetch {
            Task { await refresh(force: true) }
        }
    }

    /// Refreshes quota via official `agy -p "/usage"`. Single-flight guarded so overlapping calls never spawn extra processes.
    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }

        if !force, let fetchedAt = snapshot?.fetchedAt, Date().timeIntervalSince(fetchedAt) < 45 {
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }
        logger.info("Starting agy quota refresh (force=\(force, privacy: .public))")

        do {
            let output = try await AgyCLIRunner.fetchUsageOutput()
            let fetchedAt = Date()
            let parsed = try QuotaParser.parse(output, now: fetchedAt)

            var updatedHistory = history
            let sanitized = QuotaHistoryEngine.reconcileAndRecord(snapshot: parsed, history: &updatedHistory)

            snapshot = sanitized
            history = updatedHistory
            lastError = nil
            now = fetchedAt

            persistence.saveSnapshot(sanitized)
            persistence.saveHistory(updatedHistory)
            logger.info("Refresh succeeded with \(sanitized.windows.count, privacy: .public) windows")
        } catch {
            // Keep last valid snapshot visible (keepLast) on transient failures.
            lastError = error.localizedDescription
            logger.error("Refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func cyclePoints(for window: QuotaWindow) -> [QuotaPoint] {
        QuotaHistoryEngine.currentCyclePoints(for: window, in: history)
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
