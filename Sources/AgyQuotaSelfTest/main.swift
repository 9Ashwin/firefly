import AgyQuotaCore
import Foundation

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: Bool, _ message: String) throws {
    if !condition {
        throw TestFailure(description: message)
    }
}

private func runTest(_ name: String, _ block: () throws -> Void) -> Bool {
    do {
        try block()
        print("  ✓ \(name)")
        return true
    } catch {
        fputs("  ✗ \(name): \(error)\n", stderr)
        return false
    }
}

let shanghaiTZ = TimeZone(identifier: "Asia/Shanghai")!
var passed = 0
var failed = 0

@MainActor
func check(_ name: String, _ block: () throws -> Void) {
    if runTest(name, block) {
        passed += 1
    } else {
        failed += 1
    }
}

print("Running AgyQuotaCore tests...")

check("Parses real agy /usage output including CRLF and 1970 sentinel") {
    let sample = """
    Quota:\r
    Gemini Models          Weekly Limit Remaining     53%   2026-12-05 01:21 CST\r
    Gemini Models          Five Hour Limit Remaining  97%   2026-11-30 18:20 CST\r
    Claude and GPT models  Weekly Limit Remaining     100%  1970-01-01 08:00 CST\r
    Claude and GPT models  Five Hour Limit Remaining  100%  1970-01-01 08:00 CST\r
    """

    let now = Date(timeIntervalSince1970: 1_796_017_200)
    let snapshot = try QuotaParser.parse(sample, now: now, defaultTimeZone: shanghaiTZ)

    try expect(snapshot.windows.count == 4, "expected 4 windows, got \(snapshot.windows.count)")
    try expect(snapshot.groups.count == 2, "expected 2 groups, got \(snapshot.groups.count)")

    let gemini = snapshot.groups[0]
    try expect(gemini.displayName == "Gemini", "expected Gemini, got \(gemini.displayName)")
    try expect(gemini.windows[0].kind == .fiveHour, "5h window should sort first")
    try expect(gemini.windows[0].remainingPercent == 97, "expected 97% remaining")
    try expect(gemini.windows[0].usedPercent == 3, "expected 3% used")
    try expect(gemini.windows[1].kind == .weekly, "weekly window should sort second")
    try expect(gemini.windows[1].remainingPercent == 53, "expected 53% remaining")

    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = shanghaiTZ
    guard let reset = gemini.windows[0].resetsAt else {
        throw TestFailure(description: "expected non-nil reset date for Gemini 5h")
    }
    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: reset)
    try expect(
        comps.year == 2026 && comps.month == 11 && comps.day == 30 && comps.hour == 18 && comps.minute == 20,
        "unexpected CST reset components: \(comps)"
    )

    let claude = snapshot.groups[1]
    try expect(claude.displayName == "Claude & GPT", "expected Claude & GPT")
    try expect(claude.allNotStarted, "1970 sentinel should mark group as not started")
    try expect(snapshot.menuBarWindows.count == 2, "expected 2 menu bar windows")
}

check("Parses non-TTY pipe TSV + ISO-8601 UTC output") {
    let sample = """
    Gemini Models\tWeekly Limit Remaining\t51%\t2026-12-04T17:21:08Z
    Gemini Models\tFive Hour Limit Remaining\t92%\t2026-11-30T10:20:27Z
    Claude and GPT models\tWeekly Limit Remaining\t100%\t1970-01-01T00:00:00Z
    Claude and GPT models\tFive Hour Limit Remaining\t100%\t1970-01-01T00:00:00Z
    """

    let now = Date(timeIntervalSince1970: 1_796_017_200)
    let snapshot = try QuotaParser.parse(sample, now: now, defaultTimeZone: shanghaiTZ)

    try expect(snapshot.windows.count == 4, "expected 4 TSV windows")
    let gemini = snapshot.groups[0]
    try expect(gemini.windows[0].kind == .fiveHour, "5h window should sort first")
    try expect(gemini.windows[0].remainingPercent == 92, "expected 92% remaining")
    try expect(gemini.windows[1].remainingPercent == 51, "expected 51% remaining")

    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = shanghaiTZ
    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: gemini.windows[0].resetsAt!)
    // 2026-11-30T10:20:27Z == 2026-11-30 18:20 CST
    try expect(
        comps.year == 2026 && comps.month == 11 && comps.day == 30 && comps.hour == 18 && comps.minute == 20,
        "unexpected ISO-8601 UTC -> CST conversion: \(comps)"
    )

    let claude = snapshot.groups[1]
    try expect(claude.allNotStarted, "1970-01-01T00:00:00Z sentinel should be nil")
}

check("Filters stale backend replica rolling back to previous window") {
    var history = QuotaHistoryData()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let newReset = t0.addingTimeInterval(6 * 24 * 3600)
    let oldReset = t0.addingTimeInterval(1 * 24 * 3600)

    let fresh = QuotaWindow(
        group: "Gemini Models",
        rawLabel: "Weekly Limit Remaining",
        kind: .weekly,
        remainingPercent: 95,
        resetsAt: newReset,
        resetRaw: "new"
    )
    let snap1 = QuotaHistoryEngine.reconcileAndRecord(
        snapshot: QuotaSnapshot(fetchedAt: t0, windows: [fresh]),
        history: &history
    )
    try expect(snap1.windows[0].remainingPercent == 95, "initial reading should be 95%")

    let stale = QuotaWindow(
        group: "Gemini Models",
        rawLabel: "Weekly Limit Remaining",
        kind: .weekly,
        remainingPercent: 5,
        resetsAt: oldReset,
        resetRaw: "old"
    )
    let snap2 = QuotaHistoryEngine.reconcileAndRecord(
        snapshot: QuotaSnapshot(fetchedAt: t0.addingTimeInterval(600), windows: [stale]),
        history: &history
    )
    try expect(snap2.windows[0].remainingPercent == 95, "stale rollback must preserve 95%")
    try expect(snap2.windows[0].resetsAt == newReset, "stale rollback must preserve newer reset date")
    try expect(history.series[fresh.id]?.count == 1, "stale point must not be appended")
}

check("Compacts flat history runs and extracts current cycle points") {
    var history = QuotaHistoryData()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = t0.addingTimeInterval(4 * 3600)

    func snap(_ mins: Double, left: Double) -> QuotaSnapshot {
        let w = QuotaWindow(
            group: "Gemini Models",
            rawLabel: "Five Hour Limit Remaining",
            kind: .fiveHour,
            remainingPercent: left,
            resetsAt: reset,
            resetRaw: "r"
        )
        return QuotaSnapshot(fetchedAt: t0.addingTimeInterval(mins * 60), windows: [w])
    }

    _ = QuotaHistoryEngine.reconcileAndRecord(snapshot: snap(0, left: 100), history: &history)
    _ = QuotaHistoryEngine.reconcileAndRecord(snapshot: snap(10, left: 100), history: &history)
    _ = QuotaHistoryEngine.reconcileAndRecord(snapshot: snap(20, left: 100), history: &history)
    let last = QuotaHistoryEngine.reconcileAndRecord(snapshot: snap(30, left: 88), history: &history)

    let pts = QuotaHistoryEngine.currentCyclePoints(for: last.windows[0], in: history)
    try expect(pts.count == 3, "expected 3 compacted points, got \(pts.count)")
    try expect(pts.first?.left == 100 && pts.last?.left == 88, "unexpected endpoints")
}

check("Throws on empty or unparseable output") {
    do {
        _ = try QuotaParser.parse("  \n ")
        throw TestFailure(description: "expected emptyOutput error")
    } catch QuotaParserError.emptyOutput {
        // expected
    }

    do {
        _ = try QuotaParser.parse("Error: not authenticated")
        throw TestFailure(description: "expected noQuotaRowsFound error")
    } catch QuotaParserError.noQuotaRowsFound {
        // expected
    }
}

print("Summary: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
