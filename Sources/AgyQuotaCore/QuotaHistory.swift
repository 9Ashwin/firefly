import Foundation

public struct QuotaHistoryData: Codable, Equatable, Sendable {
    public var series: [String: [QuotaPoint]]

    public init(series: [String: [QuotaPoint]] = [:]) {
        self.series = series
    }
}

public enum QuotaHistoryEngine {
    public static let minPointGap: TimeInterval = 5 * 60
    public static let cycleSlack: TimeInterval = 5 * 60
    public static let retention: TimeInterval = 30 * 24 * 3600
    public static let maxPointsPerWindow = 500

    /// Detects stale backend replicas that temporarily return an older quota window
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

    /// Reconciles an incoming snapshot against recorded history to shield UI from
    /// stale replica rollbacks, then appends accepted points into `history`.
    public static func reconcileAndRecord(
        snapshot: QuotaSnapshot,
        history: inout QuotaHistoryData
    ) -> QuotaSnapshot {
        var sanitizedWindows: [QuotaWindow] = []
        sanitizedWindows.reserveCapacity(snapshot.windows.count)

        for window in snapshot.windows {
            var points = history.series[window.id] ?? []
            let incoming = QuotaPoint(
                at: snapshot.fetchedAt,
                left: window.remainingPercent,
                start: window.startsAt,
                resetsAt: window.resetsAt
            )

            if let newest = points.last, isStaleReplica(newest: newest, incoming: incoming) {
                // Keep the newer window's last valid reading instead of regressing.
                let preserved = QuotaWindow(
                    group: window.group,
                    rawLabel: window.rawLabel,
                    kind: window.kind,
                    remainingPercent: newest.left,
                    resetsAt: newest.resetsAt,
                    resetRaw: window.resetRaw
                )
                sanitizedWindows.append(preserved)
                continue
            }

            sanitizedWindows.append(window)

            guard window.resetsAt != nil else { continue }
            appendPoint(incoming, to: &points, now: snapshot.fetchedAt)
            history.series[window.id] = points
        }

        return QuotaSnapshot(fetchedAt: snapshot.fetchedAt, windows: sanitizedWindows)
    }

    /// Returns points belonging to the active cycle of `window`, sorted oldest-first.
    public static func currentCyclePoints(
        for window: QuotaWindow,
        in history: QuotaHistoryData
    ) -> [QuotaPoint] {
        guard let targetReset = window.resetsAt else { return [] }
        let points = history.series[window.id] ?? []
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

    /// True if `incoming` represents a new cycle relative to `previous`.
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
        // Significant refill within the same deadline also indicates a reset.
        if incoming.left - previous.left >= 15 {
            return true
        }
        return false
    }

    private static func appendPoint(_ point: QuotaPoint, to points: inout [QuotaPoint], now: Date) {
        // Prune expired points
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
            // Within minimum sample gap: replace last reading if value changed or it's the sole point in cycle.
            if abs(point.left - last.left) >= 0.05 || points.count == 1 {
                points[points.count - 1] = point
            }
        } else {
            // Collapse flat runs: if last two points and incoming all have the same value, move the last point forward.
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
        return base.appendingPathComponent("AgyQuota", isDirectory: true)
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

    public func loadSnapshot() -> QuotaSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? decoder.decode(QuotaSnapshot.self, from: data)
    }

    public func saveSnapshot(_ snapshot: QuotaSnapshot) {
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
