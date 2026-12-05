import Foundation
import FireflyCore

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

print("Running FireflyCore tests...")

check("AgyParser parses agy usage --json structured output") {
    let sample = """
    {
      "conversation_id": "",
      "status": "SUCCESS",
      "response": "ignored legacy text",
      "command": {
        "name": "usage",
        "data": {
          "description": "Within each group, models share a weekly limit and a 5-hour limit.",
          "groups": [
            {
              "name": "Gemini Models",
              "description": "Models within this group: Gemini",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.2610335350036621,
                  "reset_time": "2026-12-08T06:04:19Z"
                },
                {
                  "id": "gemini-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 0.6915907263755798,
                  "reset_time": "2026-12-05T06:21:15Z"
                }
              ]
            },
            {
              "name": "Claude and GPT models",
              "buckets": [
                {
                  "id": "3p-weekly",
                  "name": "Weekly Limit Remaining",
                  "window": "weekly",
                  "remaining_fraction": 0.3776220381259918,
                  "reset_time": "2026-12-07T06:50:03Z"
                },
                {
                  "id": "3p-5h",
                  "name": "Five Hour Limit Remaining",
                  "window": "5h",
                  "remaining_fraction": 1,
                  "reset_time": "1970-01-01T00:00:00Z"
                }
              ]
            }
          ]
        }
      }
    }
    """
    let now = Date(timeIntervalSince1970: 1_796_017_200)
    let snap = try AgyParser.parse(sample, now: now, defaultTimeZone: shanghaiTZ)

    try expect(snap.groups.count == 2, "expected 2 groups")
    try expect(snap.groups[0].displayName == "Gemini", "expected Gemini")
    try expect(snap.groups[0].windows.map(\.kind) == [.fiveHour, .weekly], "expected sorted [5h, weekly]")
    try expect(snap.groups[0].windows[0].remainingPercent == 69.2, "expected 5h 69.2%")
    try expect(snap.groups[0].windows[0].formattedPercent(mode: .remaining) == "69.2%", "expected formatted remaining 69.2%")
    try expect(snap.groups[0].windows[0].formattedPercent(mode: .used) == "30.8%", "expected formatted used 30.8%")
    try expect(snap.groups[0].windows[1].remainingPercent == 26.1, "expected 7d 26.1%")
    try expect(snap.groups[0].windows[1].formattedPercent(mode: .remaining) == "26.1%", "expected formatted remaining 26.1%")
    try expect(snap.groups[0].windows[1].formattedPercent(mode: .used) == "73.9%", "expected formatted used 73.9%")
    try expect(snap.groups[0].windows[0].resetsAt != nil && snap.groups[0].windows[1].resetsAt != nil, "expected valid reset dates")

    try expect(snap.groups[1].displayName == "Claude & GPT", "expected Claude & GPT")
    try expect(snap.groups[1].windows[0].kind == .fiveHour && snap.groups[1].windows[0].remainingPercent == 100 && snap.groups[1].windows[0].isNotStarted, "1970 sentinel should mark 5h unused")
    try expect(snap.groups[1].windows[1].kind == .weekly && snap.groups[1].windows[1].remainingPercent == 37.8 && !snap.groups[1].allNotStarted, "expected weekly 37.8% active")

    let unusedJSON = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
    """
    let unusedSnap = try AgyParser.parse(unusedJSON, now: now, defaultTimeZone: shanghaiTZ)
    try expect(unusedSnap.groups.count == 1 && unusedSnap.groups[0].allNotStarted, "all 1970 buckets should mark group unused")
}

check("AgyParser rejects legacy text output and handles JSON error/empty envelopes") {
    let legacyTSV = "Gemini Models\tWeekly Limit Remaining\t51%\t2026-12-04T17:21:08Z\n"
    do {
        _ = try AgyParser.parse(legacyTSV)
        throw TestFailure(description: "legacy TSV should be rejected")
    } catch let err as QuotaParserError {
        try expect(err == .invalidJSON, "expected invalidJSON for legacy TSV, got \(err)")
    }

    do {
        _ = try AgyParser.parse("  \n\t ")
        throw TestFailure(description: "empty output should throw emptyOutput")
    } catch let err as QuotaParserError {
        try expect(err == .emptyOutput, "expected emptyOutput, got \(err)")
    }

    let errorJSON = #"{"status":"ERROR","error":"Not logged in"}"#
    do {
        _ = try AgyParser.parse(errorJSON)
        throw TestFailure(description: "error JSON should throw")
    } catch {
        try expect(error.localizedDescription.contains("Not logged in"), "expected error message to mention Not logged in, got \(error.localizedDescription)")
    }

    let emptyGroupsJSON = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}"#
    do {
        _ = try AgyParser.parse(emptyGroupsJSON)
        throw TestFailure(description: "empty groups JSON should throw noQuotaRowsFound")
    } catch let err as QuotaParserError {
        try expect(err == .noQuotaRowsFound, "expected noQuotaRowsFound, got \(err)")
    }
}

check("AgyParser classifies structured window keys and falls back to label") {
    try expect(AgyParser.classifyWindow(window: "5h", label: "Custom") == .fiveHour, "expected 5h -> fiveHour")
    try expect(AgyParser.classifyWindow(window: "weekly", label: "Custom") == .weekly, "expected weekly -> weekly")
    try expect(AgyParser.classifyWindow(window: "monthly", label: "Custom") == .monthly, "expected monthly -> monthly")
    try expect(AgyParser.classifyWindow(window: nil, label: "Five Hour Limit Remaining") == .fiveHour, "expected nil window fallback to label")
}

check("CodexParser parses app-server account/read + account/rateLimits/read NDJSON") {
    let ndjson = """
    {"id":1,"result":{"codexHome":"/Users/demo/.codex"}}
    {"id":3,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":2,"windowDurationMins":43200,"resetsAt":1798297981},"secondary":null,"planType":"free"}}}
    {"id":2,"result":{"account":{"type":"chatgpt","email":"demo@example.com","planType":"prolite"}}}
    """
    let snap = try CodexParser.parseAppServerNDJSON(ndjson, now: Date(timeIntervalSince1970: 1_796_022_523))

    try expect(snap.provider == .codex, "expected codex provider")
    try expect(snap.plan == "Pro 100", "prolite should map to Pro 100, got \(String(describing: snap.plan))")
    try expect(snap.account == "demo@example.com", "expected email")
    try expect(snap.groups.count == 1 && snap.groups[0].windows.count == 1, "expected 1 monthly window")
    let w = snap.groups[0].windows[0]
    try expect(w.kind == .monthly, "43200m should classify as monthly")
    try expect(w.remainingPercent == 98 && w.usedPercent == 2, "expected 98% left / 2% used")
    try expect(w.resetsAt != nil, "expected valid reset timestamp")
}

check("CodexParser parses local session rollout snake_case rate_limits fallback") {
    let rollout = """
    {"timestamp":"2026-11-26T14:21:29.843Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":6.0,"window_minutes":10080,"resets_at":1796177262},"secondary":null,"plan_type":"prolite"}}}
    """
    guard let snap = CodexParser.parseSessionRollout(rollout) else {
        throw TestFailure(description: "expected rollout snapshot")
    }
    try expect(snap.plan == "Pro 100", "expected Pro 100 plan")
    try expect(snap.groups[0].windows.count == 1, "expected 1 weekly window")
    try expect(snap.groups[0].windows[0].kind == .weekly, "10080m should classify as weekly")
    try expect(snap.groups[0].windows[0].remainingPercent == 94, "expected 94% left")
}

check("CodexParser handles API-key account cleanly without throwing") {
    let ndjson = """
    {"id":2,"result":{"account":{"type":"apiKey","email":null,"planType":null}}}
    {"id":3,"result":{"rateLimits":null}}
    """
    let snap = try CodexParser.parseAppServerNDJSON(ndjson)
    try expect(snap.plan == "API", "expected API plan")
    try expect(snap.statusNote != nil, "expected API mode note")
}

check("CodexParser handles custom relay provider (requiresOpenaiAuth=false & config.toml)") {
    let ndjson = """
    {"id":2,"result":{"account":null,"requiresOpenaiAuth":false}}
    {"id":3,"result":{"rateLimits":{"primary":null,"secondary":null}}}
    """
    let snap = try CodexParser.parseAppServerNDJSON(ndjson)
    try expect(snap.plan == "API", "expected API plan for custom relay")
    try expect(snap.statusNote?.contains("自定义中转") == true, "expected custom relay status note")

    let customTOML = """
    # model_provider = "openai"
    model_provider = "relay_proxy"
    [model_providers.relay_proxy]
    base_url = "https://relay.example.com/v1"
    """
    try expect(CodexParser.detectCustomModelProvider(fromConfigTOML: customTOML) == "relay_proxy", "should detect custom model_provider")

    let officialTOML = """
    model_provider = "openai"
    [profiles.work]
    model_provider = "ignored_inside_section"
    """
    try expect(CodexParser.detectCustomModelProvider(fromConfigTOML: officialTOML) == nil, "official openai should return nil")
}

check("CodexParser falls back to rateLimitsByLimitId when top-level rateLimits has empty windows") {
    let ndjson = """
    {"id":2,"result":{"account":{"type":"chatgpt","email":"dev@example.com","planType":"plus"}}}
    {"id":3,"result":{"rateLimits":{"limitId":"codex","primary":null,"secondary":null},"rateLimitsByLimitId":{"codex_alt":{"limitId":"codex_alt","primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1798297981}}}}}
    """
    let snap = try CodexParser.parseAppServerNDJSON(ndjson)
    try expect(snap.groups[0].windows.count == 1, "expected 1 window from rateLimitsByLimitId")
    try expect(snap.groups[0].windows[0].remainingPercent == 75, "expected 75% left")
}

check("ClaudeParser parses Pro/Max subscription windows") {
    let sample = """
    Current session: 12% used · resets 7pm (Asia/Shanghai)
    Current week (all models): 81% used · resets Dec 4 at 6am (Asia/Shanghai)
    """
    let now = Date(timeIntervalSince1970: 1_796_017_200) // 2026-11-30 13:40 CST
    let snap = try ClaudeParser.parse(sample, now: now, defaultTimeZone: shanghaiTZ)

    try expect(snap.groups.count == 1, "expected 1 Claude group")
    let ws = snap.groups[0].windows
    try expect(ws.count == 2, "expected 2 windows")
    try expect(ws[0].kind == .fiveHour && ws[0].remainingPercent == 88, "expected 5h 88% left")
    try expect(ws[1].kind == .weekly && ws[1].remainingPercent == 19, "expected 7d 19% left")
    try expect(ws[0].resetsAt != nil && ws[1].resetsAt != nil, "expected parsed reset times")
}

check("ClaudeParser handles API-key session-only /usage output gracefully") {
    let sample = """
    Estimated cost:        $0.0000
    Total duration (API):  0s
    Total duration (wall): 2s
    Usage:                 0 input, 0 output, 0 cache read, 0 cache write
    """
    let snap = try ClaudeParser.parse(sample)
    try expect(snap.plan == "API", "expected API plan badge")
    try expect(snap.statusNote != nil, "expected descriptive note")
    try expect(snap.groups[0].windows.isEmpty, "expected no cycle windows in API mode")
}

check("QuotaHistoryEngine filters stale Antigravity replica rollbacks") {
    var history = QuotaHistoryData()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let newReset = t0.addingTimeInterval(6 * 24 * 3600)
    let oldReset = t0.addingTimeInterval(1 * 24 * 3600)

    let fresh = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0,
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 95, resetsAt: newReset, resetRaw: "new")
            ])
        ]
    )
    _ = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: fresh, history: &history)

    let stale = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0.addingTimeInterval(600),
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 5, resetsAt: oldReset, resetRaw: "old")
            ])
        ]
    )
    let out = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: stale, history: &history)
    try expect(out.groups[0].windows[0].remainingPercent == 95, "stale rollback must preserve 95%")
}

check("Relative update formatter never prints '0 分钟前更新'") {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    try expect(QuotaTimeFormatter.formatRelativeUpdate(t0, now: t0.addingTimeInterval(55)) == "刚刚更新", "55s -> 刚刚更新")
    try expect(QuotaTimeFormatter.formatRelativeUpdate(t0, now: t0.addingTimeInterval(65)) == "1 分钟前更新", "65s -> 1 分钟前更新")
}

check("ReleaseVerification checks SemVer, trusted URLs and SHA256SUMS.txt") {
    try expect(ReleaseVerification.isNewer(remote: "v0.3.0", than: "0.2.0"), "v0.3.0 > 0.2.0")
    try expect(!ReleaseVerification.isNewer(remote: "0.2.0", than: "0.2.0"), "same version")

    let trusted = URL(string: "https://github.com/9Ashwin/firefly/releases/download/v0.2.0/Firefly-macOS-Universal.dmg")!
    let untrusted = URL(string: "https://evil.example.com/Firefly.dmg")!
    try expect(ReleaseVerification.isTrustedURL(trusted), "official URL must pass")
    try expect(!ReleaseVerification.isTrustedURL(untrusted), "untrusted URL must fail")

    let sums = "ee65186eb982af908e0c6e1999966f625336fc629247d55f65759b327fdd3da6  Firefly-macOS-Universal.dmg\n"
    try expect(
        ReleaseVerification.parseExpectedSHA256(from: sums, assetName: "Firefly-macOS-Universal.dmg")
            == "ee65186eb982af908e0c6e1999966f625336fc629247d55f65759b327fdd3da6",
        "sha256 parse mismatch"
    )
}

check("AgyParser extracts latest logged-in account from log text and attaches it to snapshot") {
    let multiLog = """
    I1203 10:27:40.684114     154 server_oauth.go:226] OAuth: authenticated successfully as old@example.com
    I1203 10:28:13.502838     687 server_oauth.go:221] applyAuthResult: email=new@example.com, authMethod=consumer, quotaProject=
    """
    try expect(AgyParser.extractAccount(fromLogText: multiLog) == "new@example.com", "expected latest account")

    let oauthOnlyLog = "I1203 10:27:40.684114 154 server_oauth.go:226] OAuth: authenticated successfully as oauth@example.com;"
    try expect(AgyParser.extractAccount(fromLogText: oauthOnlyLog) == "oauth@example.com", "expected oauth fallback account")

    let invalidLog = """
    applyAuthResult: email=<nil>, authMethod=consumer
    applyAuthResult: email=invalid_without_at, authMethod=consumer
    """
    try expect(AgyParser.extractAccount(fromLogText: invalidLog) == nil, "invalid/nil accounts must return nil")

    let usageJSON = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.87,"reset_time":"2026-12-08T06:04:19Z"}]}]}}}
    """
    let snap = try AgyParser.parse(usageJSON, account: "  new@example.com \n")
    try expect(snap.account == "new@example.com", "expected trimmed account on snapshot")
}

check("QuotaHistoryEngine isolates account switching immediately on first poll") {
    var history = QuotaHistoryData()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let laterReset = t0.addingTimeInterval(6 * 24 * 3600)
    let earlierReset = t0.addingTimeInterval(4 * 24 * 3600)

    let oldSnap = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0,
        account: "old@example.com",
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 43, resetsAt: laterReset, resetRaw: "later")
            ])
        ]
    )
    let oldOut = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: oldSnap, history: &history)
    try expect(oldOut.groups[0].windows[0].remainingPercent == 43, "old account should start at 43%")

    let newSnap = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0.addingTimeInterval(60),
        account: "new@example.com",
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 87, resetsAt: earlierReset, resetRaw: "earlier")
            ])
        ]
    )
    let newOut = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: newSnap, history: &history)
    try expect(newOut.groups[0].windows[0].remainingPercent == 87, "new account must immediately show 87% on Poll 1")

    let oldPoints = QuotaHistoryEngine.currentCyclePoints(for: oldOut.groups[0].windows[0], account: "old@example.com", in: history)
    let newPoints = QuotaHistoryEngine.currentCyclePoints(for: newOut.groups[0].windows[0], account: "new@example.com", in: history)
    try expect(oldPoints.count == 1 && oldPoints[0].left == 43, "old account cycle points must stay isolated")
    try expect(newPoints.count == 1 && newPoints[0].left == 87, "new account cycle points must stay isolated")

    // Switching back to old account keeps its isolated series intact
    let oldSnapAgain = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0.addingTimeInterval(400),
        account: "OLD@example.com",
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 41, resetsAt: laterReset, resetRaw: "later")
            ])
        ]
    )
    let oldAgainOut = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: oldSnapAgain, history: &history)
    try expect(oldAgainOut.groups[0].windows[0].remainingPercent == 41, "switching back should update old account cleanly")
    let oldPointsAfter = QuotaHistoryEngine.currentCyclePoints(for: oldAgainOut.groups[0].windows[0], account: "old@example.com", in: history)
    try expect(oldPointsAfter.count == 2 && oldPointsAfter.last?.left == 41, "case-insensitive account key should append to old account series")
}

check("QuotaHistoryEngine confirms persistent earlier window on second consecutive poll when account is nil") {
    var history = QuotaHistoryData()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let laterReset = t0.addingTimeInterval(6 * 24 * 3600)
    let earlierReset = t0.addingTimeInterval(4 * 24 * 3600)

    let initial = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0,
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 43, resetsAt: laterReset, resetRaw: "later")
            ])
        ]
    )
    _ = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: initial, history: &history)

    // Poll 1: earlier window is preserved as transient stale replica
    let poll1 = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0.addingTimeInterval(120),
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 87, resetsAt: earlierReset, resetRaw: "earlier")
            ])
        ]
    )
    let out1 = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: poll1, history: &history)
    try expect(out1.groups[0].windows[0].remainingPercent == 43, "poll 1 earlier window should be held as pending rollback")

    // Poll 2: consecutive earlier window confirms switch
    let poll2 = ProviderQuotaSnapshot(
        provider: .antigravity,
        fetchedAt: t0.addingTimeInterval(240),
        groups: [
            QuotaGroup(provider: .antigravity, name: "Gemini Models", windows: [
                QuotaWindow(provider: .antigravity, group: "Gemini Models", rawLabel: "Weekly", kind: .weekly, remainingPercent: 86, resetsAt: earlierReset, resetRaw: "earlier")
            ])
        ]
    )
    let out2 = QuotaHistoryEngine.reconcileAndRecord(providerSnapshot: poll2, history: &history)
    try expect(out2.groups[0].windows[0].remainingPercent == 86, "poll 2 should confirm earlier window and emit 86%")

    let pts = QuotaHistoryEngine.currentCyclePoints(for: out2.groups[0].windows[0], account: nil, in: history)
    try expect(pts.count == 1 && pts[0].left == 86, "invalidated later-window points must be dropped on confirmation")
}

check("QuotaHistoryData decodes legacy JSON missing pendingRollback") {
    let legacyJSON = """
    {"series":{"antigravity|gemini models|7d":[{"at":"2026-12-03T02:00:00Z","left":44}]}}
    """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(QuotaHistoryData.self, from: Data(legacyJSON.utf8))
    try expect(decoded.series.count == 1, "expected 1 legacy series")
    try expect(decoded.pendingRollback.isEmpty, "expected empty pendingRollback for legacy JSON")
}

print("Summary: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
