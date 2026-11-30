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
        let requiresOpenaiAuth: Bool?
        let rateLimits: RateLimitBucket?
        let rateLimitsByLimitId: [String: RateLimitBucket]?

        enum CodingKeys: String, CodingKey {
            case account
            case requiresOpenaiAuth, requires_openai_auth
            case rateLimits, rate_limits
            case rateLimitsByLimitId, rate_limits_by_limit_id
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.account = try c.decodeIfPresent(AccountInfo.self, forKey: .account)
            self.requiresOpenaiAuth = try c.decodeIfPresent(Bool.self, forKey: .requiresOpenaiAuth)
                ?? c.decodeIfPresent(Bool.self, forKey: .requires_openai_auth)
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
            if let v = try? c.decodeIfPresent(Int.self, forKey: .windowDurationMins) {
                self.windowDurationMins = v
            } else if let v = try? c.decodeIfPresent(Double.self, forKey: .windowDurationMins) {
                self.windowDurationMins = Int(v.rounded())
            } else if let v = try? c.decodeIfPresent(Int.self, forKey: .window_minutes) {
                self.windowDurationMins = v
            } else if let v = try? c.decodeIfPresent(Double.self, forKey: .window_minutes) {
                self.windowDurationMins = Int(v.rounded())
            } else {
                self.windowDurationMins = nil
            }
            if let ts = try? c.decodeIfPresent(Double.self, forKey: .resetsAt) {
                self.resetsAt = ts
            } else if let ts = try? c.decodeIfPresent(Double.self, forKey: .resets_at) {
                self.resetsAt = ts
            } else if let iso = (try? c.decodeIfPresent(String.self, forKey: .resetsAt))
                ?? (try? c.decodeIfPresent(String.self, forKey: .resets_at)),
                let parsed = AgyParser.parseResetDate(iso) {
                self.resetsAt = parsed.timeIntervalSince1970
            } else {
                self.resetsAt = nil
            }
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
        var requiresOpenaiAuth: Bool?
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
            if let reqAuth = result.requiresOpenaiAuth {
                requiresOpenaiAuth = reqAuth
            }
            if let acct = result.account {
                if let t = acct.type, !t.isEmpty { accountType = t }
                if let e = acct.email, !e.isEmpty { email = e }
                if let p = acct.planType, !p.isEmpty { accountPlan = p }
            }
            if let rl = result.rateLimits, !extractWindows(from: rl).isEmpty {
                bucket = rl
            } else if let map = result.rateLimitsByLimitId {
                if let codexBucket = map["codex"], !extractWindows(from: codexBucket).isEmpty {
                    bucket = codexBucket
                } else if let anyBucket = map.values.first(where: { !extractWindows(from: $0).isEmpty }) {
                    bucket = anyBucket
                } else if bucket == nil {
                    bucket = result.rateLimits ?? map["codex"] ?? map.values.first
                }
            } else if let rl = result.rateLimits, bucket == nil {
                bucket = rl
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

        if requiresOpenaiAuth == false {
            return customProviderSnapshot(providerName: nil, now: now)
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

    /// Creates a neutral non-error snapshot for custom third-party relay / API providers configured in `~/.codex/config.toml`.
    public static func customProviderSnapshot(providerName: String?, now: Date = Date()) -> ProviderQuotaSnapshot {
        let note = "当前为自定义中转 / API 模式，无官方周期限额"
        let subtitle: String? = providerName.flatMap { $0.isEmpty ? nil : $0 }
        let group = QuotaGroup(
            provider: .codex,
            name: "Codex",
            subtitle: subtitle,
            plan: "API",
            statusNote: note,
            windows: []
        )
        return ProviderQuotaSnapshot(
            provider: .codex,
            fetchedAt: now,
            account: subtitle,
            plan: "API",
            groups: [group],
            statusNote: note
        )
    }

    /// Detects whether `~/.codex/config.toml` points to a non-OpenAI `model_provider` or custom `base_url`.
    /// Returns the provider name (or `"自定义中转"`) when a third-party relay is configured, or `nil` for official OpenAI.
    public static func detectCustomModelProvider(fromConfigTOML toml: String) -> String? {
        var inTopLevel = true
        var configuredProvider: String?
        var topLevelBaseURL: String?

        for rawLine in toml.split(whereSeparator: \.isNewline) {
            let stripped = stripTOMLComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty else { continue }

            if stripped.hasPrefix("[") && stripped.hasSuffix("]") {
                inTopLevel = false
                continue
            }

            guard inTopLevel, let eq = stripped.firstIndex(of: "=") else { continue }
            let key = stripped[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let val = unquoteTOMLString(String(stripped[stripped.index(after: eq)...]))

            if key == "model_provider", !val.isEmpty {
                configuredProvider = val
            } else if (key == "openai_base_url" || key == "base_url"), !val.isEmpty {
                topLevelBaseURL = val
            }
        }

        if let provider = configuredProvider, provider.lowercased() != "openai" {
            return provider
        }

        if let url = topLevelBaseURL?.lowercased(),
           !url.contains("api.openai.com"),
           !url.contains("chatgpt.com") {
            return "自定义中转"
        }

        return nil
    }

    private static func stripTOMLComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "#" && !inSingle && !inDouble {
                return String(line[..<idx])
            }
        }
        return line
    }

    private static func unquoteTOMLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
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
