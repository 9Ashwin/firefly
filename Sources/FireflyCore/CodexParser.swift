import Foundation

public enum CodexParser {
    private struct RPCEnvelope: Decodable {
        let id: Int?
        let result: ResultPayload?
        let error: RPCError?
    }

    private struct RPCError: Decodable {
        let message: String?
    }

    private struct ResultPayload: Decodable {
        let account: AccountInfo?
        let rateLimits: RateLimitBucket?
        let rateLimitsByLimitId: [String: RateLimitBucket]?

        enum CodingKeys: String, CodingKey {
            case account
            case rateLimits, rate_limits
            case rateLimitsByLimitId, rate_limits_by_limit_id
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.account = try c.decodeIfPresent(AccountInfo.self, forKey: .account)
            self.rateLimits = try c.decodeIfPresent(RateLimitBucket.self, forKey: .rateLimits)
                ?? c.decodeIfPresent(RateLimitBucket.self, forKey: .rate_limits)
            self.rateLimitsByLimitId = try c.decodeIfPresent([String: RateLimitBucket].self, forKey: .rateLimitsByLimitId)
                ?? c.decodeIfPresent([String: RateLimitBucket].self, forKey: .rate_limits_by_limit_id)
        }
    }

    private struct AccountInfo: Decodable {
        let type: String?
        let email: String?
        let planType: String?

        enum CodingKeys: String, CodingKey {
            case type, email
            case planType, plan_type
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.type = try c.decodeIfPresent(String.self, forKey: .type)
            self.email = try c.decodeIfPresent(String.self, forKey: .email)
            self.planType = try c.decodeIfPresent(String.self, forKey: .planType)
                ?? c.decodeIfPresent(String.self, forKey: .plan_type)
        }
    }

    private struct RateLimitBucket: Decodable {
        let limitId: String?
        let limitName: String?
        let primary: WindowEntry?
        let secondary: WindowEntry?
        let planType: String?

        enum CodingKeys: String, CodingKey {
            case limitId, limit_id
            case limitName, limit_name
            case primary, secondary
            case planType, plan_type
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.limitId = try c.decodeIfPresent(String.self, forKey: .limitId)
                ?? c.decodeIfPresent(String.self, forKey: .limit_id)
            self.limitName = try c.decodeIfPresent(String.self, forKey: .limitName)
                ?? c.decodeIfPresent(String.self, forKey: .limit_name)
            self.primary = try c.decodeIfPresent(WindowEntry.self, forKey: .primary)
            self.secondary = try c.decodeIfPresent(WindowEntry.self, forKey: .secondary)
            self.planType = try c.decodeIfPresent(String.self, forKey: .planType)
                ?? c.decodeIfPresent(String.self, forKey: .plan_type)
        }
    }

    private struct WindowEntry: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercent, used_percent
            case windowDurationMins, window_minutes
            case resetsAt, resets_at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let v = try c.decodeIfPresent(Double.self, forKey: .usedPercent) {
                self.usedPercent = v
            } else if let v = try c.decodeIfPresent(Double.self, forKey: .used_percent) {
                self.usedPercent = v
            } else {
                throw DecodingError.keyNotFound(CodingKeys.usedPercent, .init(codingPath: decoder.codingPath, debugDescription: "Missing usedPercent"))
            }
            self.windowDurationMins = try c.decodeIfPresent(Int.self, forKey: .windowDurationMins)
                ?? c.decodeIfPresent(Int.self, forKey: .window_minutes)
            self.resetsAt = try c.decodeIfPresent(Double.self, forKey: .resetsAt)
                ?? c.decodeIfPresent(Double.self, forKey: .resets_at)
        }
    }

    private struct RolloutLine: Decodable {
        struct Payload: Decodable {
            let type: String?
            let rate_limits: RateLimitBucket?
        }
        let timestamp: String?
        let type: String?
        let payload: Payload?
    }

    /// Parses NDJSON lines returned by `codex app-server` for `account/read` (id=2) and `account/rateLimits/read` (id=3).
    public static func parseAppServerNDJSON(_ rawOutput: String, now: Date = Date()) throws -> ProviderQuotaSnapshot {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuotaParserError.emptyOutput
        }

        let decoder = JSONDecoder()
        var email: String?
        var accountType: String?
        var accountPlan: String?
        var sawAccountReply = false
        var bucket: RateLimitBucket?
        var rpcErrorMessage: String?

        for line in trimmed.split(whereSeparator: \.isNewline) {
            let lineStr = String(line).trimmingCharacters(in: .whitespaces)
            guard lineStr.hasPrefix("{"), let data = lineStr.data(using: .utf8) else { continue }
            guard let env = try? decoder.decode(RPCEnvelope.self, from: data) else { continue }

            if let errMsg = env.error?.message, !errMsg.isEmpty, env.id == 3 || rpcErrorMessage == nil {
                rpcErrorMessage = errMsg
            }
            guard let result = env.result else { continue }

            if env.id == 2 {
                sawAccountReply = true
            }
            if let acct = result.account {
                if let t = acct.type, !t.isEmpty { accountType = t }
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
        let windows = extractWindows(from: bucket)

        if !windows.isEmpty {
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

        if let accountType, accountType.lowercased().contains("api") {
            let note = "当前为 API Key 模式，无周期限额"
            let group = QuotaGroup(
                provider: .codex,
                name: "Codex",
                subtitle: email,
                plan: "API",
                statusNote: note,
                windows: []
            )
            return ProviderQuotaSnapshot(
                provider: .codex,
                fetchedAt: now,
                account: email,
                plan: "API",
                groups: [group],
                statusNote: note
            )
        }

        if sawAccountReply && accountType == nil && email == nil {
            let note = "尚未登录 Codex，请在终端运行 codex login"
            let group = QuotaGroup(
                provider: .codex,
                name: "Codex",
                statusNote: note,
                windows: []
            )
            return ProviderQuotaSnapshot(
                provider: .codex,
                fetchedAt: now,
                groups: [group],
                statusNote: note
            )
        }

        if let rpcErrorMessage {
            throw NSError(
                domain: "CodexParser",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: rpcErrorMessage]
            )
        }

        throw QuotaParserError.noQuotaRowsFound
    }

    /// Fallback parser for local Codex CLI session rollout files (`~/.codex/sessions/**/*.jsonl`).
    /// Scans lines in reverse to find the most recent `token_count` event carrying `rate_limits`.
    public static func parseSessionRollout(_ content: String, now: Date = Date()) -> ProviderQuotaSnapshot? {
        let decoder = JSONDecoder()
        let lines = content.split(whereSeparator: \.isNewline)

        var fallbackSnapshot: ProviderQuotaSnapshot?

        for rawLine in lines.reversed() {
            guard rawLine.contains("\"rate_limits\"") else { continue }
            guard let data = String(rawLine).data(using: .utf8),
                  let entry = try? decoder.decode(RolloutLine.self, from: data),
                  let bucket = entry.payload?.rate_limits else {
                continue
            }

            let windows = extractWindows(from: bucket)
            guard !windows.isEmpty else { continue }

            let planDisplay = formatPlanName(bucket.planType)
            let fetchedAt = entry.timestamp.flatMap { AgyParser.parseResetDate($0) } ?? now
            let group = QuotaGroup(
                provider: .codex,
                name: "Codex",
                subtitle: "本地会话记录",
                plan: planDisplay,
                windows: windows
            )
            let snapshot = ProviderQuotaSnapshot(
                provider: .codex,
                fetchedAt: fetchedAt,
                plan: planDisplay,
                groups: [group]
            )
            if bucket.limitId == nil || bucket.limitId == "codex" {
                return snapshot
            }
            if fallbackSnapshot == nil {
                fallbackSnapshot = snapshot
            }
        }
        return fallbackSnapshot
    }

    private static func extractWindows(from bucket: RateLimitBucket?) -> [QuotaWindow] {
        guard let bucket else { return [] }
        var windows: [QuotaWindow] = []
        if let primary = bucket.primary {
            windows.append(makeWindow(from: primary, group: "Codex", fallbackLabel: "Primary"))
        }
        if let secondary = bucket.secondary {
            windows.append(makeWindow(from: secondary, group: "Codex", fallbackLabel: "Secondary"))
        }
        return windows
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
