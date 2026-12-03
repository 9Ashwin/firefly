import CFNetwork
import Foundation
import FireflyCore

enum AgentRunnerError: Error, LocalizedError {
    case binaryNotFound(AgentProvider)
    case nonZeroExit(Int32, String)
    case timedOut(AgentProvider)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let provider):
            return "未检测到 \(provider.cliName)"
        case .nonZeroExit(let code, let detail):
            let msg = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return msg.isEmpty ? "CLI 退出码 \(code)" : String(msg.prefix(160))
        case .timedOut(let provider):
            return "\(provider.displayName) 查询超时（已保留上次缓存）"
        }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) { self.value = value }

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

enum AgentCLIRunner {
    static func findBinary(for provider: AgentProvider) -> String? {
        let fm = FileManager.default
        let envKey: String
        switch provider {
        case .antigravity: envKey = "AGY_BIN"
        case .codex: envKey = "CODEX_BIN"
        case .claudeCode: envKey = "CLAUDE_BIN"
        }

        if let envOverride = ProcessInfo.processInfo.environment[envKey],
           !envOverride.isEmpty,
           fm.isExecutableFile(atPath: envOverride) {
            return envOverride
        }

        let name = provider.cliName
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "\(home)/.npm-global/bin/\(name)",
            "\(home)/.volta/bin/\(name)",
            "\(home)/.bun/bin/\(name)",
            "\(home)/Library/pnpm/\(name)",
            "\(home)/.asdf/shims/\(name)",
            "\(home)/.local/share/mise/shims/\(name)",
            "/usr/bin/\(name)"
        ]

        // Include nvm-installed Node versions (newest first) for npm-installed CLIs like codex/claude.
        let nvmVersionsDir = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmVersionsDir) {
            for version in versions.sorted(by: >) {
                candidates.append("\(nvmVersionsDir)/\(version)/bin/\(name)")
            }
        }

        if provider == .codex {
            candidates.append("/Applications/Codex.app/Contents/Resources/codex")
        }

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/\(name)")
            }
        }

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func installedProviders() -> [AgentProvider] {
        AgentProvider.allCases.filter { findBinary(for: $0) != nil }
    }

    static func fetchQuota(for provider: AgentProvider) async throws -> ProviderQuotaSnapshot {
        guard let binary = findBinary(for: provider) else {
            throw AgentRunnerError.binaryNotFound(provider)
        }

        switch provider {
        case .antigravity:
            return try await fetchAntigravityQuota(binary: binary)

        case .codex:
            do {
                let out = try await runCodexAppServer(binary: binary, timeoutSeconds: 12)
                return try CodexParser.parseAppServerNDJSON(out, now: Date())
            } catch let appServerError {
                // If user configured a custom third-party relay in ~/.codex/config.toml,
                // show a clean neutral API/relay note rather than a warning or stale rollout.
                if let customProvider = detectCustomCodexProvider() {
                    return CodexParser.customProviderSnapshot(providerName: customProvider, now: Date())
                }
                // Fallback for older codex CLI builds (without app-server) or transient RPC errors:
                // read the latest rate_limits snapshot from local Codex CLI session rollouts.
                if let fallback = readLatestCodexSessionRollout() {
                    return fallback
                }
                throw appServerError
            }

        case .claudeCode:
            let out = try await runSimpleCommand(
                provider: .claudeCode,
                binary: binary,
                arguments: ["-p", "/usage"],
                timeoutSeconds: 15
            )
            return try ClaudeParser.parse(out, now: Date(), account: detectClaudeAccount())
        }
    }

    private static func fetchAntigravityQuota(binary: String) async throws -> ProviderQuotaSnapshot {
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("firefly-agy-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }

        let out: String
        let account: String?
        do {
            out = try await runSimpleCommand(
                provider: .antigravity,
                binary: binary,
                arguments: ["--log-file", logURL.path, "-p", "/usage", "--print-timeout", "20s"],
                timeoutSeconds: 25
            )
            if let data = try? Data(contentsOf: logURL) {
                let logText = String(decoding: data, as: UTF8.self)
                account = AgyParser.extractAccount(fromLogText: logText)
            } else {
                account = nil
            }
        } catch AgentRunnerError.nonZeroExit(_, let detail)
            where detail.localizedCaseInsensitiveContains("log-file") {
            out = try await runSimpleCommand(
                provider: .antigravity,
                binary: binary,
                arguments: ["-p", "/usage", "--print-timeout", "20s"],
                timeoutSeconds: 25
            )
            let cliLogURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".gemini/antigravity-cli/cli.log")
            if let data = readTailData(of: cliLogURL, maxBytes: 256 * 1024) {
                account = AgyParser.extractAccount(fromLogText: String(decoding: data, as: UTF8.self))
            } else {
                account = nil
            }
        }

        return try AgyParser.parse(out, now: Date(), account: account)
    }

    private static func detectClaudeAccount() -> String? {
        struct ClaudeConfigSnippet: Decodable {
            struct OAuthAccount: Decodable {
                let emailAddress: String?
            }
            let oauthAccount: OAuthAccount?
        }

        var candidates: [URL] = []
        if let configDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !configDir.isEmpty {
            candidates.append(
                URL(fileURLWithPath: configDir, isDirectory: true).appendingPathComponent(".claude.json")
            )
        }
        candidates.append(
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        )

        let decoder = JSONDecoder()
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let parsed = try? decoder.decode(ClaudeConfigSnippet.self, from: data),
                  let email = parsed.oauthAccount?.emailAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !email.isEmpty else {
                continue
            }
            return email
        }
        return nil
    }

    private static func baseEnvironment(forBinary binary: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        var pathParts: [String] = []
        if let binary {
            let binDir = URL(fileURLWithPath: binary).deletingLastPathComponent().path
            if !binDir.isEmpty { pathParts.append(binDir) }
        }
        pathParts.append(contentsOf: [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            existingPath
        ])
        env["PATH"] = pathParts.joined(separator: ":")
        env["NO_COLOR"] = "1"
        applySystemProxy(to: &env)
        return env
    }

    /// Reads macOS System Proxy settings so LaunchServices-launched `.app` instances
    /// forward the active system HTTP/HTTPS/SOCKS proxy to CLI subprocesses.
    private static func applySystemProxy(to env: inout [String: String]) {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return
        }

        func hasEnv(_ keys: [String]) -> Bool {
            keys.contains { !(env[$0] ?? "").isEmpty }
        }

        if !hasEnv(["HTTPS_PROXY", "https_proxy"]),
           let enabled = settings[kCFNetworkProxiesHTTPSEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = url
            env["https_proxy"] = url
        }

        if !hasEnv(["HTTP_PROXY", "http_proxy"]),
           let enabled = settings[kCFNetworkProxiesHTTPEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesHTTPPort as String] as? Int, port > 0 {
            let url = "http://\(host):\(port)"
            env["HTTP_PROXY"] = url
            env["http_proxy"] = url
        }

        if !hasEnv(["ALL_PROXY", "all_proxy"]),
           let enabled = settings[kCFNetworkProxiesSOCKSEnable as String] as? Int, enabled == 1,
           let host = settings[kCFNetworkProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = settings[kCFNetworkProxiesSOCKSPort as String] as? Int, port > 0 {
            let url = "socks5://\(host):\(port)"
            env["ALL_PROXY"] = url
            env["all_proxy"] = url
        }

        if !hasEnv(["NO_PROXY", "no_proxy"]),
           let exceptions = settings[kCFNetworkProxiesExceptionsList as String] as? [String],
           !exceptions.isEmpty {
            let joined = exceptions.filter { $0 != "<local>" }.joined(separator: ",")
            if !joined.isEmpty {
                env["NO_PROXY"] = joined
                env["no_proxy"] = joined
            }
        }
    }

    private static func runSimpleCommand(
        provider: AgentProvider,
        binary: String,
        arguments: [String],
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = arguments
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                process.environment = baseEnvironment(forBinary: binary)

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let lock = NSLock()
                var didFinish = false
                var timedOut = false

                let timeoutItem = DispatchWorkItem {
                    lock.lock()
                    let shouldKill = !didFinish
                    if shouldKill { timedOut = true }
                    lock.unlock()
                    if shouldKill && process.isRunning {
                        process.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + timeoutSeconds,
                    execute: timeoutItem
                )

                do {
                    try process.run()
                } catch {
                    timeoutItem.cancel()
                    continuation.resume(throwing: error)
                    return
                }

                let group = DispatchGroup()
                let stdoutBox = LockedBox(Data())
                let stderrBox = LockedBox(Data())

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    stdoutBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()
                timeoutItem.cancel()

                lock.lock()
                didFinish = true
                let wasTimedOut = timedOut
                lock.unlock()

                if wasTimedOut {
                    continuation.resume(throwing: AgentRunnerError.timedOut(provider))
                    return
                }

                let stdoutText = String(data: stdoutBox.get(), encoding: .utf8) ?? ""
                let stderrText = String(data: stderrBox.get(), encoding: .utf8) ?? ""

                if process.terminationStatus != 0 {
                    let detail = stderrText.isEmpty ? stdoutText : stderrText
                    continuation.resume(throwing: AgentRunnerError.nonZeroExit(process.terminationStatus, detail))
                    return
                }

                continuation.resume(returning: stdoutText)
            }
        }
    }

    /// Talks official stdio JSON-RPC to `codex app-server` to read `account/read` and `account/rateLimits/read`.
    private static func runCodexAppServer(binary: String, timeoutSeconds: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = ["app-server"]
                process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                process.environment = baseEnvironment(forBinary: binary)

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let collectedData = LockedBox(Data())
                let sentFollowUp = LockedBox(false)
                let gotId2 = LockedBox(false)
                let gotId3 = LockedBox(false)
                let done = DispatchSemaphore(value: 0)
                let finishedFlag = LockedBox(false)

                let finishOnce: @Sendable () -> Void = {
                    if !finishedFlag.get() {
                        finishedFlag.set(true)
                        done.signal()
                    }
                }

                let followUpRequests = """
                {"jsonrpc":"2.0","method":"initialized","params":{}}
                {"jsonrpc":"2.0","id":2,"method":"account/read","params":{}}
                {"jsonrpc":"2.0","id":3,"method":"account/rateLimits/read","params":{}}

                """

                let sendFollowUpOnce: @Sendable () -> Void = {
                    if !sentFollowUp.get() {
                        sentFollowUp.set(true)
                        if let payload = followUpRequests.data(using: .utf8) {
                            try? stdinPipe.fileHandleForWriting.write(contentsOf: payload)
                        }
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        finishOnce()
                        return
                    }
                    // Accumulate raw bytes so multi-byte UTF-8 sequences split across chunks
                    // (e.g. non-ASCII macOS hostnames) are never dropped.
                    var buffer = collectedData.get()
                    buffer.append(chunk)
                    collectedData.set(buffer)

                    // Only inspect complete newline-terminated JSON lines so we never
                    // terminate codex app-server mid-line while a response is still streaming.
                    guard let lastNL = buffer.lastIndex(of: 0x0A) else { return }
                    let completeText = String(decoding: buffer[..<lastNL], as: UTF8.self)
                    for line in completeText.split(separator: "\n") {
                        guard let data = String(line).data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let idVal = obj["id"] as? Int else {
                            continue
                        }
                        if idVal == 1 { sendFollowUpOnce() }
                        if idVal == 2 { gotId2.set(true) }
                        if idVal == 3 { gotId3.set(true) }
                    }
                    if gotId2.get() && gotId3.get() {
                        handle.readabilityHandler = nil
                        finishOnce()
                    }
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }

                let initRequest = """
                {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"firefly","version":"0.2.3"}}}

                """
                if let payload = initRequest.data(using: .utf8) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: payload)
                }

                // Fallback timer in case an older server expects `initialized` before responding to `initialize`.
                let followUpFallback = DispatchWorkItem {
                    sendFollowUpOnce()
                }
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + 1.5,
                    execute: followUpFallback
                )

                let waitResult = done.wait(timeout: .now() + timeoutSeconds)
                followUpFallback.cancel()
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                try? stdinPipe.fileHandleForWriting.close()
                if process.isRunning {
                    process.terminate()
                }
                process.waitUntilExit()

                let output = String(decoding: collectedData.get(), as: UTF8.self)
                if waitResult == .timedOut && !gotId3.get() {
                    continuation.resume(throwing: AgentRunnerError.timedOut(.codex))
                    return
                }
                continuation.resume(returning: output)
            }
        }
    }

    private static func codexHomeURL() -> URL {
        if let envHome = ProcessInfo.processInfo.environment["CODEX_HOME"], !envHome.isEmpty {
            return URL(fileURLWithPath: envHome, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    /// Reads `~/.codex/config.toml` to detect a custom third-party `model_provider` or `base_url`.
    private static func detectCustomCodexProvider() -> String? {
        let configURL = codexHomeURL().appendingPathComponent("config.toml")
        guard let content = try? String(contentsOf: configURL, encoding: .utf8) else {
            return nil
        }
        return CodexParser.detectCustomModelProvider(fromConfigTOML: content)
    }

    /// Scans the most recently modified local Codex rollout JSONL files (`~/.codex/sessions/`)
    /// for the latest `rate_limits` record as a fallback when `codex app-server` is unavailable.
    private static func readLatestCodexSessionRollout() -> ProviderQuotaSnapshot? {
        let fm = FileManager.default
        let sessionsDir = codexHomeURL().appendingPathComponent("sessions", isDirectory: true)
        guard fm.fileExists(atPath: sessionsDir.path) else { return nil }

        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var files: [(url: URL, mtime: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true else {
                continue
            }
            files.append((fileURL, vals.contentModificationDate ?? .distantPast))
        }

        // Check up to the 8 newest session logs
        for item in files.sorted(by: { $0.mtime > $1.mtime }).prefix(8) {
            guard let data = readTailData(of: item.url, maxBytes: 512 * 1024) else {
                continue
            }
            let text = String(decoding: data, as: UTF8.self)
            if let parsed = CodexParser.parseSessionRollout(text, now: Date()) {
                return parsed
            }
        }
        return nil
    }

    private static func readTailData(of url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let truncated = fileSize > UInt64(maxBytes)
        if truncated {
            try? handle.seek(toOffset: fileSize - UInt64(maxBytes))
        } else {
            try? handle.seek(toOffset: 0)
        }
        guard let raw = try? handle.readToEnd() else { return nil }
        if truncated, let firstNewline = raw.firstIndex(of: 0x0A) {
            return raw[raw.index(after: firstNewline)...]
        }
        return raw
    }
}
