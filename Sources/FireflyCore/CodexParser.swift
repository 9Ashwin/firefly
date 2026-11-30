import Foundation

public enum CodexParser {
    private struct RPCEnvelope: Decodable {
        let id: Int?
        let result: ResultPayload?
    }

    private struct ResultPayload: Decodable {
        let account: AccountInfo?
        let rateLimits: RateLimitBucket?
        let rateLimitsByLimitId: [String: RateLimitBucket]?
    }

    private struct AccountInfo: Decodable {
        let email: String?
        let planType: String?
    }

    private struct RateLimitBucket: Decodable {
        let limitId: String?
        let limitName: String?
        let primary: WindowEntry?
        let secondary: WindowEntry?
        let planType: String?
    }

    private struct WindowEntry: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?
    }

    /// Parses NDJSON lines returned by `codex app-server` for `account/read` (id=2) and `account/rateLimits/read` (id=3).
    public static func parseAppServerNDJSON(_ rawOutput: String, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuotaParserError.emptyOutput
        }

        let decoder = JSONDecoder()
        var email: String?
        var accountPlan: String?
        var bucket: RateLimitBucket?

        for line in trimmed.split(whereSeparator: \.isNewline) {
            let lineStr = String(line).trimmingCharacters(in: .whitespaces)
            guard lineStr.hasPrefix("{"), let data = lineStr.data(using: .utf8) else { continue }
            guard let env = try? decoder.decode(RPCEnvelope.self, from: data), let result = env.result else {
                continue
            }

            if let acct = result.account {
                if let e = acct.email, !e.isEmpty { email = e }
                if let p = acct.planType, !p.isEmpty { accountPlan = p }
            }
            if let rl = result.rateLimits {
                bucket = rl
            } else if let map = result.rateLimitsByLimitId, let first = map["codex"] ?? map.values.first {
                bucket = first
            }
        }

        let planDisplay = formatPlanName(accountPlan ?? bucket?.planType)
        var windows: [QuotaWindow] = []

        if let bucket {
            if let primary = bucket.primary {
                windows.append(makeWindow(from: primary, group: "Codex", fallbackLabel: "Primary"))
            }
            if let secondary = bucket.secondary {
                windows.append(makeWindow(from: secondary, group: "Codex", fallbackLabel: "Secondary"))
            }
        }

        guard !windows.isEmpty else {
            throw QuotaParserError.noQuotaRowsFound
        }

        let group = QuotaGroup(
            provider: .codex,
            name: "Codex",
            subtitle: email,
            plan: planDisplay,
            windows: windows
        )
        return ProviderQuotaSnapshot(
            provider: .codex,
            fetchedAt: now,
            account: email,
            plan: planDisplay,
            groups: [group]
        )
    }

    private static func makeWindow(from entry: WindowEntry, group: String, fallbackLabel: String) -> QuotaWindow {
        let kind = classifyDuration(minutes: entry.windowDurationMins, fallback: fallbackLabel)
        let remaining = max(0, min(100, 100 - entry.usedPercent))
        let resetsAt: Date? = entry.resetsAt.flatMap { ts in
            ts > 86_400 ? Date(timeIntervalSince1970: ts) : nil
        }
        return QuotaWindow(
            provider: .codex,
            group: group,
            rawLabel: kind.shortTitle,
            kind: kind,
            remainingPercent: remaining,
            resetsAt: resetsAt,
            resetRaw: resetsAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""
        )
    }

    private static func classifyDuration(minutes: Int?, fallback: String) -> QuotaWindowKind {
        guard let minutes else { return .other(fallback) }
        switch minutes {
        case 240...360:
            return .fiveHour
        case 9_000...11_520:
            return .weekly
        case 38_000...46_080:
            return .monthly
        default:
            if minutes >= 1440 {
                return .other("\(minutes / 1440) 天")
            }
            if minutes >= 60 {
                return .other("\(minutes / 60) 小时")
            }
            return .other("\(minutes) 分钟")
        }
    }

    public static func formatPlanName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "prolite", "pro_lite", "pro-lite": return "Pro 100"
        case "pro": return "Pro"
        case "plus": return "Plus"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        default: return raw.capitalized
        }
    }
}
