import Foundation

public enum QuotaDisplayMode: String, CaseIterable, Codable, Sendable {
    case remaining
    case used

    public var label: String {
        switch self {
        case .remaining: return "剩余"
        case .used: return "已用"
        }
    }
}

public enum QuotaWindowKind: Hashable, Codable, Sendable {
    case fiveHour
    case weekly
    case other(String)

    public var shortTitle: String {
        switch self {
        case .fiveHour: return "5 小时"
        case .weekly: return "7 天"
        case .other(let raw): return raw
        }
    }

    public var shortTag: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "7d"
        case .other(let raw): return raw
        }
    }

    public var span: TimeInterval? {
        switch self {
        case .fiveHour: return 5 * 3600
        case .weekly: return 7 * 24 * 3600
        case .other: return nil
        }
    }

    public var sortRank: Int {
        switch self {
        case .fiveHour: return 0
        case .weekly: return 1
        case .other: return 2
        }
    }

    public var key: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "7d"
        case .other(let raw): return raw.lowercased()
        }
    }
}

public struct QuotaWindow: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let group: String
    public let rawLabel: String
    public let kind: QuotaWindowKind
    public let remainingPercent: Double
    public let resetsAt: Date?
    public let resetRaw: String

    public init(
        group: String,
        rawLabel: String,
        kind: QuotaWindowKind,
        remainingPercent: Double,
        resetsAt: Date?,
        resetRaw: String
    ) {
        self.id = "\(group.lowercased())|\(kind.key)"
        self.group = group
        self.rawLabel = rawLabel
        self.kind = kind
        self.remainingPercent = min(100, max(0, remainingPercent))
        self.resetsAt = resetsAt
        self.resetRaw = resetRaw
    }

    public var usedPercent: Double {
        max(0, min(100, 100 - remainingPercent))
    }

    public var isNotStarted: Bool {
        resetsAt == nil
    }

    public var startsAt: Date? {
        guard let resetsAt, let span = kind.span else { return nil }
        return resetsAt.addingTimeInterval(-span)
    }

    public func displayedPercent(mode: QuotaDisplayMode) -> Double {
        switch mode {
        case .remaining: return remainingPercent
        case .used: return usedPercent
        }
    }

    public func formattedPercent(mode: QuotaDisplayMode) -> String {
        let value = displayedPercent(mode: mode)
        if abs(value.rounded() - value) < 0.05 {
            return "\(Int(value.rounded()))%"
        }
        return String(format: "%.1f%%", value)
    }
}

public struct QuotaGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let windows: [QuotaWindow]

    public init(name: String, windows: [QuotaWindow]) {
        self.id = name.lowercased()
        self.name = name
        self.windows = windows.sorted {
            if $0.kind.sortRank != $1.kind.sortRank {
                return $0.kind.sortRank < $1.kind.sortRank
            }
            return $0.rawLabel < $1.rawLabel
        }
    }

    public var displayName: String {
        switch name.lowercased() {
        case "gemini models": return "Gemini"
        case "claude and gpt models": return "Claude & GPT"
        default: return name
        }
    }

    public var allNotStarted: Bool {
        !windows.isEmpty && windows.allSatisfy(\.isNotStarted)
    }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
    public let fetchedAt: Date
    public let windows: [QuotaWindow]

    public init(fetchedAt: Date, windows: [QuotaWindow]) {
        self.fetchedAt = fetchedAt
        self.windows = windows
    }

    public var groups: [QuotaGroup] {
        var order: [String] = []
        var grouped: [String: [QuotaWindow]] = [:]
        for window in windows {
            if grouped[window.group] == nil {
                order.append(window.group)
            }
            grouped[window.group, default: []].append(window)
        }
        return order.map { name in
            QuotaGroup(name: name, windows: grouped[name] ?? [])
        }
    }

    /// Primary windows shown in the compact menu bar item (prefers Gemini 5h & 7d).
    public var menuBarWindows: [QuotaWindow] {
        if let gemini = groups.first(where: { $0.name.localizedCaseInsensitiveContains("gemini") }) {
            return Array(gemini.windows.prefix(2))
        }
        if let first = groups.first {
            return Array(first.windows.prefix(2))
        }
        return []
    }
}

public struct QuotaPoint: Codable, Equatable, Sendable {
    public let at: Date
    public let left: Double
    public let start: Date?
    public let resetsAt: Date?

    public init(at: Date, left: Double, start: Date?, resetsAt: Date?) {
        self.at = at
        self.left = min(100, max(0, left))
        self.start = start
        self.resetsAt = resetsAt
    }
}
