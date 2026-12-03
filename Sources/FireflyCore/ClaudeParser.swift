import Foundation

public enum ClaudeParser {
    // Matches lines like:
    // "Current session: 12% used · resets 7pm (Asia/Shanghai)"
    // "Current week (all models): 81% used · resets Nov 4 at 6am (Asia/Shanghai)"
    // "Current session: 37.5% used · resets 2026-11-19T15:00:00.000Z"
    private static let usageLinePattern = #"^([^:\n]+?):\s*(\d+(?:\.\d+)?)%\s*used(?:\s*[·•\-]\s*resets\s+(.+?))?\s*$"#

    /// Parses stdout of `claude -p "/usage"`.
    /// Supports both Claude Pro/Max subscription windows and API-key / custom-gateway session-only output.
    public static func parse(
        _ rawOutput: String,
        now: Date = Date(),
        defaultTimeZone: TimeZone = .current,
        account: String? = nil
    ) throws -> ProviderQuotaSnapshot {
        let cleaned = AgyParser.stripANSI(rawOutput)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuotaParserError.emptyOutput
        }

        let regex = try NSRegularExpression(pattern: usageLinePattern, options: [.caseInsensitive])
        var windows: [QuotaWindow] = []

        for rawLine in cleaned.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            guard let match = regex.firstMatch(in: line, range: range), match.numberOfRanges >= 3 else {
                continue
            }

            let rawLabel = nsLine.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let pctText = nsLine.substring(with: match.range(at: 2))
            let resetRaw = match.range(at: 3).location != NSNotFound
                ? nsLine.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)
                : ""

            guard let usedPct = Double(pctText) else { continue }
            let kind = classifyClaudeWindow(rawLabel)
            let resetsAt = parseClaudeReset(resetRaw, now: now, defaultTimeZone: defaultTimeZone)

            windows.append(
                QuotaWindow(
                    provider: .claudeCode,
                    group: "Claude Code",
                    rawLabel: rawLabel,
                    kind: kind,
                    remainingPercent: max(0, min(100, 100 - usedPct)),
                    resetsAt: resetsAt,
                    resetRaw: resetRaw
                )
            )
        }

        if !windows.isEmpty {
            let normalizedAccount = account?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanAccount = (normalizedAccount?.isEmpty == false) ? normalizedAccount : nil
            let group = QuotaGroup(
                provider: .claudeCode,
                name: "Claude Code",
                subtitle: cleanAccount,
                plan: "Subscription",
                windows: windows
            )
            return ProviderQuotaSnapshot(
                provider: .claudeCode,
                fetchedAt: now,
                account: cleanAccount,
                plan: "Subscription",
                groups: [group]
            )
        }

        // Handle API-key / custom provider mode where `/usage` only reports session cost & token stats.
        if cleaned.localizedCaseInsensitiveContains("Estimated cost")
            || cleaned.localizedCaseInsensitiveContains("Total cost")
            || cleaned.localizedCaseInsensitiveContains("Total duration") {
            let note = "当前为 API / 按量模式，无周期限额"
            let group = QuotaGroup(
                provider: .claudeCode,
                name: "Claude Code",
                plan: "API",
                statusNote: note,
                windows: []
            )
            return ProviderQuotaSnapshot(
                provider: .claudeCode,
                fetchedAt: now,
                plan: "API",
                groups: [group],
                statusNote: note
            )
        }

        throw QuotaParserError.noQuotaRowsFound
    }

    private static func classifyClaudeWindow(_ rawLabel: String) -> QuotaWindowKind {
        let lower = rawLabel.lowercased()
        if lower.contains("current session") || lower.contains("5 hour") || lower.contains("five hour") {
            return .fiveHour
        }
        if lower.contains("current week") {
            if lower.contains("all models") || !lower.contains("(") {
                return .weekly
            }
            if let open = rawLabel.firstIndex(of: "("), let close = rawLabel.lastIndex(of: ")"), open < close {
                let scope = String(rawLabel[rawLabel.index(after: open)..<close])
                    .replacingOccurrences(of: " only", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespaces)
                return .other("7 天 · \(scope)")
            }
            return .weekly
        }
        return .other(rawLabel)
    }

    public static func parseClaudeReset(_ raw: String, now: Date, defaultTimeZone: TimeZone) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // ISO-8601 format first (e.g. "2026-11-19T15:00:00.000Z")
        if let iso = AgyParser.parseResetDate(trimmed, defaultTimeZone: defaultTimeZone) {
            return iso
        }

        // Extract optional "(Asia/Shanghai)" or "(UTC)" timezone suffix
        var tz = defaultTimeZone
        var body = trimmed
        if let open = trimmed.lastIndex(of: "("), let close = trimmed.lastIndex(of: ")"), open < close {
            let tzName = String(trimmed[trimmed.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            if let parsedTZ = TimeZone(identifier: tzName) ?? TimeZone(abbreviation: tzName) {
                tz = parsedTZ
            }
            body = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces)
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let nowComps = cal.dateComponents([.year, .month, .day], from: now)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = tz
        formatter.calendar = cal

        // Case 1: "Nov 4 at 6am" / "Nov 4 at 6:30pm"
        let withMonthFormats = ["MMM d 'at' h:mma", "MMM d 'at' ha", "MMM d, h:mma", "MMM d, ha"]
        for fmt in withMonthFormats {
            formatter.dateFormat = "yyyy " + fmt
            let year = nowComps.year ?? 2026
            if let candidate = formatter.date(from: "\(year) \(body)") {
                if candidate < now.addingTimeInterval(-36 * 3600),
                   let nextYear = cal.date(byAdding: .year, value: 1, to: candidate) {
                    return nextYear
                }
                return candidate
            }
        }

        // Case 2: time-only "7pm" / "2:10am" / "12am"
        let timeOnlyFormats = ["h:mma", "ha"]
        for fmt in timeOnlyFormats {
            formatter.dateFormat = fmt
            if let parsedTime = formatter.date(from: body) {
                let hm = cal.dateComponents([.hour, .minute], from: parsedTime)
                var combined = nowComps
                combined.hour = hm.hour
                combined.minute = hm.minute
                combined.second = 0
                if let candidate = cal.date(from: combined) {
                    if candidate <= now.addingTimeInterval(-60),
                       let tomorrow = cal.date(byAdding: .day, value: 1, to: candidate) {
                        return tomorrow
                    }
                    return candidate
                }
            }
        }

        return nil
    }
}
