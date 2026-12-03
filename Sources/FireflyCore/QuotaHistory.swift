import Foundation

public struct QuotaHistoryData: Codable, Equatable, Sendable {
    public var series: [String: [QuotaPoint]]
    public var pendingRollback: [String: QuotaPoint]

    public init(
        series: [String: [QuotaPoint]] = [:],
        pendingRollback: [String: QuotaPoint] = [:]
    ) {
        self.series = series
        self.pendingRollback = pendingRollback
    }

    private enum CodingKeys: String, CodingKey {
        case series
        case pendingRollback
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.series = try container.decodeIfPresent([String: [QuotaPoint]].self, forKey: .series) ?? [:]
        self.pendingRollback = try container.decodeIfPresent([String: QuotaPoint].self, forKey: .pendingRollback) ?? [:]
    }
}

public enum QuotaHistoryEngine {
    public static let minPointGap: TimeInterval = 5 * 60
    public static let cycleSlack: TimeInterval = 5 * 60
    public static let retention: TimeInterval = 30 * 24 * 3600
    public static let maxPointsPerWindow = 500

    public static func normalizeAccount(_ account: String?) -> String? {
        guard let trimmed = account?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }

    public static func seriesKey(for window: QuotaWindow, account: String?) -> String {
        if let normalized = normalizeAccount(account) {
            return "\(window.id)@\(normalized)"
        }
        return window.id
    }

    /// Detects stale backend replicas (specifically Antigravity) returning an older quota window
    /// after a newer window has already been observed and has not yet ended.
    public static func isStaleReplica(newest: QuotaPoint, incoming: QuotaPoint) -> Bool {
        guard let newestStart = newest.start,
              let newestReset = newest.resetsAt,
              let incomingStart = incoming.start,
              incoming.resetsAt != nil else {
            return false
        }
        return incoming.at >= newest.at
            && incomingStart < newestStart.addingTimeInterval(-cycleSlack)
            && newestReset > incoming.at
    }

    private static func isSameQuotaWindow(_ a: QuotaPoint, _ b: QuotaPoint) -> Bool {
        guard let aReset = a.resetsAt, let bReset = b.resetsAt else {
            return false
        }
        return abs(aReset.timeIntervalSince(bReset)) <= cycleSlack
    }

    public static func reconcileAndRecord(
        providerSnapshot: ProviderQuotaSnapshot,
        history: inout QuotaHistoryData
    ) -> ProviderQuotaSnapshot {
        let filterStale = providerSnapshot.provider == .antigravity
        var sanitizedGroups: [QuotaGroup] = []

        for group in providerSnapshot.groups {
            var sanitizedWindows: [QuotaWindow] = []
            for window in group.windows {
                let key = seriesKey(for: window, account: providerSnapshot.account)
                var points = history.series[key] ?? []
                let incoming = QuotaPoint(
                    at: providerSnapshot.fetchedAt,
                    left: window.remainingPercent,
                    start: window.startsAt,
                    resetsAt: window.resetsAt
                )

                if filterStale, let newest = points.last, isStaleReplica(newest: newest, incoming: incoming) {
                    if let pending = history.pendingRollback[key],
                       isSameQuotaWindow(pending, incoming),
                       let incomingStart = incoming.start {
                        history.pendingRollback.removeValue(forKey: key)
                        let invalidatedStartCutoff = incomingStart.addingTimeInterval(cycleSlack)
                        points.removeAll { pt in
                            guard let ptStart = pt.start, let ptReset = pt.resetsAt else { return false }
                            return ptStart > invalidatedStartCutoff && ptReset > incoming.at
                        }
                        appendPoint(incoming, to: &points, now: providerSnapshot.fetchedAt)
                        history.series[key] = points
                        sanitizedWindows.append(window)
                        continue
                    }

                    history.pendingRollback[key] = incoming
                    let preservedResetRaw = newest.resetsAt.map { ISO8601DateFormatter().string(from: $0) } ?? window.resetRaw
                    let preserved = QuotaWindow(
                        provider: window.provider,
                        group: window.group,
                        rawLabel: window.rawLabel,
                        kind: window.kind,
                        remainingPercent: newest.left,
                        resetsAt: newest.resetsAt,
                        resetRaw: preservedResetRaw
                    )
                    sanitizedWindows.append(preserved)
                    continue
                }

                history.pendingRollback.removeValue(forKey: key)
                sanitizedWindows.append(window)

                guard window.resetsAt != nil else { continue }
                appendPoint(incoming, to: &points, now: providerSnapshot.fetchedAt)
                history.series[key] = points
            }

            sanitizedGroups.append(
                QuotaGroup(
                    provider: group.provider,
                    name: group.name,
                    subtitle: group.subtitle,
                    plan: group.plan,
                    statusNote: group.statusNote,
                    windows: sanitizedWindows
                )
            )
        }

        return ProviderQuotaSnapshot(
            provider: providerSnapshot.provider,
            fetchedAt: providerSnapshot.fetchedAt,
            account: providerSnapshot.account,
            plan: providerSnapshot.plan,
            groups: sanitizedGroups,
            statusNote: providerSnapshot.statusNote,
            errorMessage: providerSnapshot.errorMessage
        )
    }

    public static func currentCyclePoints(
        for window: QuotaWindow,
        account: String? = nil,
        in history: QuotaHistoryData
    ) -> [QuotaPoint] {
        guard let targetReset = window.resetsAt else { return [] }
        let points = history.series[seriesKey(for: window, account: account)] ?? []
        guard !points.isEmpty else { return [] }

        let targetStart = window.startsAt
        let matching = points.filter { pt in
            guard let ptReset = pt.resetsAt else { return false }
            if abs(ptReset.timeIntervalSince(targetReset)) <= cycleSlack {
                return true
            }
            if let targetStart, let ptStart = pt.start {
                return abs(ptStart.timeIntervalSince(targetStart)) <= cycleSlack
            }
            return false
        }
        return matching.sorted { $0.at < $1.at }
    }

    public static func startsNewCycle(previous: QuotaPoint, incoming: QuotaPoint) -> Bool {
        if let prevReset = previous.resetsAt, let nextReset = incoming.resetsAt {
            if incoming.at >= prevReset {
                return true
            }
            let delta = nextReset.timeIntervalSince(prevReset)
            let elapsed = max(0, incoming.at.timeIntervalSince(previous.at))
            if delta > elapsed + cycleSlack {
                return true
            }
        }
        if incoming.left - previous.left >= 15 {
            return true
        }
        return false
    }

    private static func appendPoint(_ point: QuotaPoint, to points: inout [QuotaPoint], now: Date) {
        let cutoff = now.addingTimeInterval(-retention)
        if !points.isEmpty {
            points.removeAll { $0.at < cutoff }
        }

        guard let last = points.last else {
            points.append(point)
            return
        }

        if startsNewCycle(previous: last, incoming: point) {
            points.append(point)
        } else if point.at.timeIntervalSince(last.at) < minPointGap {
            if abs(point.left - last.left) >= 0.05 || points.count == 1 {
                points[points.count - 1] = point
            }
        } else {
            if points.count >= 2 {
                let prev = points[points.count - 2]
                let sameCycle = !startsNewCycle(previous: prev, incoming: last)
                if sameCycle
                    && abs(prev.left - last.left) < 0.05
                    && abs(last.left - point.left) < 0.05 {
                    points[points.count - 1] = point
                    return
                }
            }
            points.append(point)
        }

        if points.count > maxPointsPerWindow {
            points.removeFirst(points.count - maxPointsPerWindow)
        }
    }
}

public struct QuotaPersistence: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL = QuotaPersistence.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
    }

    public static func defaultDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Firefly", isDirectory: true)
    }

    private var snapshotURL: URL { directoryURL.appendingPathComponent("last-snapshot.json") }
    private var historyURL: URL { directoryURL.appendingPathComponent("history.json") }

    private var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return enc
    }

    private var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    public func loadSnapshot() -> MultiAgentSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? decoder.decode(MultiAgentSnapshot.self, from: data)
    }

    public func saveSnapshot(_ snapshot: MultiAgentSnapshot) {
        writeAtomic(snapshot, to: snapshotURL)
    }

    public func loadHistory() -> QuotaHistoryData {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? decoder.decode(QuotaHistoryData.self, from: data) else {
            return QuotaHistoryData()
        }
        return decoded
    }

    public func saveHistory(_ history: QuotaHistoryData) {
        writeAtomic(history, to: historyURL)
    }

    private func writeAtomic<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let data = try encoder.encode(value)
            try data.write(to: url, options: [.atomic])
        } catch {
            // Non-fatal persistence error; keep in-memory state working.
        }
    }
}
