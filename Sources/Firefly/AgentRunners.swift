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
            "/usr/bin/\(name)"
        ]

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
            let out = try await runSimpleCommand(
                provider: .antigravity,
                binary: binary,
                arguments: ["-p", "/usage", "--print-timeout", "20s"],
                timeoutSeconds: 25
            )
            return try AgyParser.parse(out, now: Date())

        case .codex:
            let out = try await runCodexAppServer(binary: binary, timeoutSeconds: 10)
            return try CodexParser.parseAppServerNDJSON(out, now: Date())

        case .claudeCode:
            let out = try await runSimpleCommand(
                provider: .claudeCode,
                binary: binary,
                arguments: ["-p", "/usage"],
                timeoutSeconds: 15
            )
            return try ClaudeParser.parse(out, now: Date())
        }
    }

    private static func baseEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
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
                process.environment = baseEnvironment()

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
                process.environment = baseEnvironment()

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let collected = LockedBox("")
                let done = DispatchSemaphore(value: 0)
                let finishedFlag = LockedBox(false)

                let finishOnce: @Sendable () -> Void = {
                    if !finishedFlag.get() {
                        finishedFlag.set(true)
                        done.signal()
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        finishOnce()
                        return
                    }
                    if let text = String(data: chunk, encoding: .utf8) {
                        let updated = collected.get() + text
                        collected.set(updated)
                        if updated.contains("\"id\":2") && updated.contains("\"id\":3") {
                            handle.readabilityHandler = nil
                            finishOnce()
                        }
                    }
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }

                let requests = """
                {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"firefly","version":"0.2.0"}}}
                {"jsonrpc":"2.0","method":"initialized","params":{}}
                {"jsonrpc":"2.0","id":2,"method":"account/read","params":{}}
                {"jsonrpc":"2.0","id":3,"method":"account/rateLimits/read","params":{}}

                """
                if let payload = requests.data(using: .utf8) {
                    stdinPipe.fileHandleForWriting.write(payload)
                }

                let waitResult = done.wait(timeout: .now() + timeoutSeconds)
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                try? stdinPipe.fileHandleForWriting.close()
                if process.isRunning {
                    process.terminate()
                }
                process.waitUntilExit()

                let output = collected.get()
                if waitResult == .timedOut && !output.contains("\"id\":3") {
                    continuation.resume(throwing: AgentRunnerError.timedOut(.codex))
                    return
                }
                continuation.resume(returning: output)
            }
        }
    }
}
