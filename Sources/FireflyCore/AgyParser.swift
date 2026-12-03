import Foundation

public enum QuotaParserError: Error, LocalizedError, Equatable {
    case emptyOutput
    case noQuotaRowsFound
    case invalidJSON

    public var errorDescription: String? {
        switch self {
        case .emptyOutput:
            return "CLI 返回了空内容"
        case .noQuotaRowsFound:
            return "未解析到周期额度数据"
        case .invalidJSON:
            return "返回数据格式无法解析"
        }
    }
}

public enum AgyParser {
    private static let ansiPattern = #"\u{001B}\[[0-9;]*[A-Za-z]"#
    private static let rowPattern = #"^(.+?)\s{2,}(.+?)\s{2,}(\d+(?:\.\d+)?)%\s+(.+?)\s*$"#
    private static let datePattern = #"^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})(?:\s+([A-Za-z0-9_+\-/:]+))?$"#
    private static let authLogPatterns = [
        #"applyAuthResult:\s*email=([^\s,;]+)"#,
        #"authenticated successfully as\s+([^\s,;]+)"#,
    ]

    public static func parse(
        _ rawOutput: String,
        now: Date = Date(),
        defaultTimeZone: TimeZone = .current,
        account: String? = nil
    ) throws -> ProviderQuotaSnapshot {
        let cleaned = stripANSI(rawOutput)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuotaParserError.emptyOutput
        }

        let rowRegex = try NSRegularExpression(pattern: rowPattern)
        var order: [String] = []
        var grouped: [String: [QuotaWindow]] = [:]

        for rawLine in cleaned.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.caseInsensitiveCompare("Quota:") == .orderedSame {
                continue
            }

            let parsedRow: (group: String, label: String, percentText: String, resetRaw: String)?
            let tabFields = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }

            if tabFields.count >= 4, tabFields[2].hasSuffix("%") {
                parsedRow = (tabFields[0], tabFields[1], String(tabFields[2].dropLast()), tabFields[3])
            } else {
                let nsLine = line as NSString
                let range = NSRange(location: 0, length: nsLine.length)
                if let match = rowRegex.firstMatch(in: line, range: range), match.numberOfRanges == 5 {
                    parsedRow = (
                        nsLine.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces),
                        nsLine.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces),
                        nsLine.substring(with: match.range(at: 3)),
                        nsLine.substring(with: match.range(at: 4)).trimmingCharacters(in: .whitespaces)
                    )
                } else {
                    parsedRow = nil
                }
            }

            guard let row = parsedRow, let percent = Double(row.percentText) else { continue }
            let kind = classifyWindow(row.label)
            let resetsAt = parseResetDate(row.resetRaw, defaultTimeZone: defaultTimeZone)

            if grouped[row.group] == nil {
                order.append(row.group)
            }
            grouped[row.group, default: []].append(
                QuotaWindow(
                    provider: .antigravity,
                    group: row.group,
                    rawLabel: row.label,
                    kind: kind,
                    remainingPercent: percent,
                    resetsAt: resetsAt,
                    resetRaw: row.resetRaw
                )
            )
        }

        guard !order.isEmpty else {
            throw QuotaParserError.noQuotaRowsFound
        }

        let groups = order.map { name in
            QuotaGroup(provider: .antigravity, name: name, windows: grouped[name] ?? [])
        }
        let normalizedAccount = normalizeDisplayAccount(account)
        return ProviderQuotaSnapshot(
            provider: .antigravity,
            fetchedAt: now,
            account: normalizedAccount,
            groups: groups
        )
    }

    public static func extractAccount(fromLogText logText: String) -> String? {
        let regexes = authLogPatterns.compactMap { try? NSRegularExpression(pattern: $0) }
        guard !regexes.isEmpty else { return nil }

        for rawLine in logText.split(whereSeparator: \.isNewline).reversed() {
            let line = String(rawLine)
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            for regex in regexes {
                guard let match = regex.firstMatch(in: line, range: range),
                      match.numberOfRanges >= 2 else {
                    continue
                }
                var candidate = nsLine.substring(with: match.range(at: 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                while let last = candidate.last, ",;)".contains(last) {
                    candidate.removeLast()
                }
                candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty && candidate != "<nil>" && candidate.contains("@") {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func normalizeDisplayAccount(_ account: String?) -> String? {
        guard let trimmed = account?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    public static func classifyWindow(_ label: String) -> QuotaWindowKind {
        let lower = label.lowercased()
        if lower.contains("five hour") || lower.contains("5 hour") || lower.contains("5-hour") {
            return .fiveHour
        }
        if lower.contains("weekly") || lower.contains("7 day") || lower.contains("7-day") {
            return .weekly
        }
        if lower.contains("monthly") || lower.contains("30 day") {
            return .monthly
        }
        let cleaned = label
            .replacingOccurrences(of: "Limit Remaining", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Remaining", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        return .other(cleaned.isEmpty ? label : cleaned)
    }

    public static func parseResetDate(_ raw: String, defaultTimeZone: TimeZone = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("1970-01-01") {
            return nil
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = iso.date(from: trimmed) {
            return parsed.timeIntervalSince1970 <= 86_400 ? nil : parsed
        }
        iso.formatOptions = [.withInternetDateTime]
        if let parsed = iso.date(from: trimmed) {
            return parsed.timeIntervalSince1970 <= 86_400 ? nil : parsed
        }

        guard let regex = try? NSRegularExpression(pattern: datePattern) else { return nil }
        let nsRaw = trimmed as NSString
        let range = NSRange(location: 0, length: nsRaw.length)
        guard let match = regex.firstMatch(in: trimmed, range: range) else { return nil }

        let dateTimePart = nsRaw.substring(with: match.range(at: 1))
        let tzToken: String? = match.range(at: 2).location != NSNotFound
            ? nsRaw.substring(with: match.range(at: 2))
            : nil

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = resolveTimeZone(tzToken, fallback: defaultTimeZone)

        guard let parsed = formatter.date(from: dateTimePart) else { return nil }
        return parsed.timeIntervalSince1970 <= 86_400 ? nil : parsed
    }

    private static func resolveTimeZone(_ token: String?, fallback: TimeZone) -> TimeZone {
        guard let token, !token.isEmpty else { return fallback }
        if token == "CST", fallback.secondsFromGMT() == 8 * 3600 {
            return TimeZone(identifier: "Asia/Shanghai") ?? fallback
        }
        if let tz = TimeZone(identifier: token) { return tz }
        if let tz = TimeZone(abbreviation: token) { return tz }
        return fallback
    }

    public static func stripANSI(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: ansiPattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}

public enum QuotaTimeFormatter {
    public static func formatCompactDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int(seconds / 60))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)天\(hours)小时" : "\(days)天"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)小时\(minutes)分" : "\(hours)小时"
        }
        return "\(minutes)分钟"
    }

    public static func formatResetClock(_ resetsAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let resetsAt else { return "未开始" }
        let clockFormatter = DateFormatter()
        clockFormatter.locale = Locale(identifier: "en_US_POSIX")
        clockFormatter.calendar = calendar
        clockFormatter.timeZone = calendar.timeZone
        if calendar.isDate(resetsAt, inSameDayAs: now) {
            clockFormatter.dateFormat = "HH:mm"
        } else {
            clockFormatter.dateFormat = "MM-dd HH:mm"
        }
        return clockFormatter.string(from: resetsAt)
    }

    public static func formatRelativeUpdate(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "尚未更新" }
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 {
            return "刚刚更新"
        }
        let minutes = Int(elapsed / 60)
        if minutes < 60 {
            return "\(minutes) 分钟前更新"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) 小时前更新"
        }
        let days = hours / 24
        return "\(days) 天前更新"
    }
}
