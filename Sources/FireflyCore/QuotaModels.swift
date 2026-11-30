import Foundation

public enum AgentProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case antigravity
    case codex
    case claudeCode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        }
    }

    public var shortTabName: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex: return "Codex"
        case .claudeCode: return "Claude"
        }
    }

    public var sectionHeader: String {
        switch self {
        case .antigravity: return "ANTIGRAVITY"
        case .codex: return "CODEX"
        case .claudeCode: return "CLAUDE CODE"
        }
    }

    public var cliName: String {
        switch self {
        case .antigravity: return "agy"
        case .codex: return "codex"
        case .claudeCode: return "claude"
        }
    }
}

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
    case monthly
    case other(String)

    public var shortTitle: String {
        switch self {
        case .fiveHour: return "5 小时"
        case .weekly: return "7 天"
        case .monthly: return "本月"
        case .other(let raw): return raw
        }
    }

    public var shortTag: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "7d"
        case .monthly: return "30d"
        case .other(let raw): return String(raw.prefix(4))
        }
    }

    public var span: TimeInterval? {
        switch self {
        case .fiveHour: return 5 * 3600
        case .weekly: return 7 * 24 * 3600
        case .monthly: return 30 * 24 * 3600
        case .other: return nil
        }
    }

    public var sortRank: Int {
        switch self {
        case .fiveHour: return 0
        case .weekly: return 1
        case .monthly: return 2
        case .other: return 3
        }
    }

    public var key: String {
        switch self {
        case .fiveHour: return "5h"
        case .weekly: return "7d"
        case .monthly: return "30d"
        case .other(let raw): return raw.lowercased()
        }
    }
}

public struct QuotaWindow: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let provider: AgentProvider
    public let group: String
    public let rawLabel: String
    public let kind: QuotaWindowKind
    public let remainingPercent: Double
    public let resetsAt: Date?
    public let resetRaw: String

    public init(
        provider: AgentProvider,
        group: String,
        rawLabel: String,
        kind: QuotaWindowKind,
        remainingPercent: Double,
        resetsAt: Date?,
        resetRaw: String
    ) {
        self.id = "\(provider.rawValue)|\(group.lowercased())|\(kind.key)"
        self.provider = provider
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

public struct QuotaGroup: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let provider: AgentProvider
    public let name: String
    public let subtitle: String?
    public let plan: String?
    public let statusNote: String?
    public let windows: [QuotaWindow]

    public init(
        provider: AgentProvider,
        name: String,
        subtitle: String? = nil,
        plan: String? = nil,
        statusNote: String? = nil,
        windows: [QuotaWindow]
    ) {
        self.id = "\(provider.rawValue)|\(name.lowercased())"
        self.provider = provider
        self.name = name
        self.subtitle = subtitle
        self.plan = plan
        self.statusNote = statusNote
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

public struct ProviderQuotaSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: AgentProvider { provider }
    public let provider: AgentProvider
    public let fetchedAt: Date
    public let account: String?
    public let plan: String?
    public let groups: [QuotaGroup]
    public let statusNote: String?
    public let errorMessage: String?

    public init(
        provider: AgentProvider,
        fetchedAt: Date,
        account: String? = nil,
        plan: String? = nil,
        groups: [QuotaGroup],
        statusNote: String? = nil,
        errorMessage: String? = nil
    ) {
        self.provider = provider
        self.fetchedAt = fetchedAt
        self.account = account
        self.plan = plan
        self.groups = groups
        self.statusNote = statusNote
        self.errorMessage = errorMessage
    }

    public var allWindows: [QuotaWindow] {
        groups.flatMap(\.windows)
    }
}

public struct MultiAgentSnapshot: Codable, Equatable, Sendable {
    public let fetchedAt: Date
    public let providers: [ProviderQuotaSnapshot]

    public init(fetchedAt: Date, providers: [ProviderQuotaSnapshot]) {
        self.fetchedAt = fetchedAt
        self.providers = providers
    }

    public var allGroups: [QuotaGroup] {
        providers.flatMap(\.groups)
    }

    public func menuBarWindows(pinnedGroupId: String? = nil) -> [QuotaWindow] {
        let groupsWithWindows = allGroups.filter { !$0.windows.isEmpty }
        if let pinnedGroupId,
           let pinned = groupsWithWindows.first(where: { $0.id == pinnedGroupId.lowercased() }) {
            return Array(pinned.windows.prefix(2))
        }
        if let gemini = groupsWithWindows.first(where: { $0.provider == .antigravity && $0.name.localizedCaseInsensitiveContains("gemini") }) {
            return Array(gemini.windows.prefix(2))
        }
        if let first = groupsWithWindows.first {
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
