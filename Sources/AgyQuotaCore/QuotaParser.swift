import Foundation

public enum QuotaParserError: Error, LocalizedError, Equatable {
    case emptyOutput
    case noQuotaRowsFound

    public var errorDescription: String? {
        switch self {
        case .emptyOutput:
            return "agy 返回了空内容"
        case .noQuotaRowsFound:
            return "未解析到额度数据，请确认已登录 agy"
        }
    }
}

public enum QuotaParser {
    private static let ansiPattern = #"\u{001B}\[[0-9;]*[A-Za-z]"#
    private static let rowPattern = #"^(.+?)\s{2,}(.+?)\s{2,}(\d+(?:\.\d+)?)%\s+(.+?)\s*$"#
    private static let datePattern = #"^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})(?:\s+([A-Za-z0-9_+\-/:]+))?$"#

    /// Parses raw stdout of `agy -p "/usage"` into a structured `QuotaSnapshot`.
    public static func parse(_ rawOutput: String, now: Date = Date(), defaultTimeZone: TimeZone = .current) throws -> QuotaSnapshot {
        let cleaned = stripANSI(rawOutput)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuotaParserError.emptyOutput
        }

        let rowRegex = try NSRegularExpression(pattern: rowPattern)
        var windows: [QuotaWindow] = []

        for rawLine in cleaned.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.caseInsensitiveCompare("Quota:") == .orderedSame {
                continue
            }

            let parsedRow: (group: String, label: String, percentText: String, resetRaw: String)?

            // Non-TTY pipe output uses single-tab TSV columns:
            // "Gemini Models\tFive Hour Limit Remaining\t92%\t2026-11-30T10:20:27Z"
            let tabFields = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            if tabFields.count >= 4, tabFields[2].hasSuffix("%") {
                parsedRow = (
                    tabFields[0],
                    tabFields[1],
                    String(tabFields[2].dropLast()),
                    tabFields[3]
                )
            } else {
                // TTY pretty-printed output uses 2+ spaces between columns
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

            windows.append(
                QuotaWindow(
                    group: row.group,
                    rawLabel: row.label,
                    kind: kind,
                    remainingPercent: percent,
                    resetsAt: resetsAt,
                    resetRaw: row.resetRaw
                )
            )
        }

        guard !windows.isEmpty else {
            throw QuotaParserError.noQuotaRowsFound
        }

        return QuotaSnapshot(fetchedAt: now, windows: windows)
    }

    public static func classifyWindow(_ label: String) -> QuotaWindowKind {
        let lower = label.lowercased()
        if lower.contains("five hour") || lower.contains("5 hour") || lower.contains("5-hour") {
            return .fiveHour
        }
        if lower.contains("weekly") || lower.contains("7 day") || lower.contains("7-day") {
            return .weekly
        }
        let cleaned = label
            .replacingOccurrences(of: "Limit Remaining", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Remaining", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        return .other(cleaned.isEmpty ? label : cleaned)
    }

    public static func parseResetDate(_ raw: String, defaultTimeZone: TimeZone = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        // Epoch sentinel (1970-01-01 ...) indicates the quota window has not started yet.
        if trimmed.hasPrefix("1970-01-01") {
            return nil
        }

        // First try ISO-8601 (non-TTY pipe output, e.g. "2026-11-30T10:20:27Z")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = iso.date(from: trimmed) {
            return parsed.timeIntervalSince1970 <= 86_400 ? nil : parsed
        }
        iso.formatOptions = [.withInternetDateTime]
        if let parsed = iso.date(from: trimmed) {
            return parsed.timeIntervalSince1970 <= 86_400 ? nil : parsed
        }

        // Fallback: TTY output ("2026-11-30 18:20 CST")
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
        if parsed.timeIntervalSince1970 <= 86_400 {
            return nil
        }
        return parsed
    }

    private static func resolveTimeZone(_ token: String?, fallback: TimeZone) -> TimeZone {
        guard let token, !token.isEmpty else { return fallback }
        // Handle CST carefully: in China/Asia locales CST means Asia/Shanghai (+08:00),
        // whereas Foundation's abbreviation map defaults CST to America/Chicago (-06:00).
        if token == "CST", fallback.secondsFromGMT() == 8 * 3600 {
            return TimeZone(identifier: "Asia/Shanghai") ?? fallback
        }
        if let tz = TimeZone(identifier: token) {
            return tz
        }
        if let tz = TimeZone(abbreviation: token) {
            return tz
        }
        return fallback
    }

    private static func stripANSI(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: ansiPattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}

public enum QuotaTimeFormatter {
    public static func formatResetSummary(_ resetsAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let resetsAt else { return "未使用" }
        let remaining = resetsAt.timeIntervalSince(now)
        let clockFormatter = DateFormatter()
        clockFormatter.locale = Locale(identifier: "en_US_POSIX")
        clockFormatter.calendar = calendar
        clockFormatter.timeZone = calendar.timeZone

        let dateLabel: String
        if calendar.isDate(resetsAt, inSameDayAs: now) {
            clockFormatter.dateFormat = "HH:mm"
            dateLabel = clockFormatter.string(from: resetsAt)
        } else {
            clockFormatter.dateFormat = "MM-dd HH:mm"
            dateLabel = clockFormatter.string(from: resetsAt)
        }

        if remaining <= 60 {
            return "即将重置 (\(dateLabel))"
        }
        return "\(dateLabel) · \(formatDuration(remaining))"
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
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

    public static func formatRelativeUpdate(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "尚未更新" }
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 45 {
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
