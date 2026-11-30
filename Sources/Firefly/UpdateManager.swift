import AppKit
import CryptoKit
import Foundation
import Observation
import OSLog
import FireflyCore

private let updateLogger = Logger(subsystem: "dev.ashwin.firefly", category: "updater")

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available(ReleaseInfo)
    case downloading(String)
    case installing(String)
    case error(String)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}

private struct GitHubWebRelease: Decodable {
    let tagName: String
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
    }
}

private struct GitHubAPIRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String
        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let htmlURL: String
    let draft: Bool?
    let prerelease: Bool?
    let assets: [Asset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

@MainActor
@Observable
final class UpdateManager {
    static let shared = UpdateManager()

    var status: UpdateStatus = .idle

    var currentVersion: String {
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !version.isEmpty {
            return version
        }
        return "0.2.0"
    }

    private var didScheduleInitialCheck = false

    func scheduleSilentStartupCheck() {
        guard !didScheduleInitialCheck else { return }
        didScheduleInitialCheck = true

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self else { return }
            await self.checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !status.isBusy else { return }
        if userInitiated {
            status = .checking
        }

        do {
            let release = try await fetchLatestRelease()
            if let release {
                status = .available(release)
                updateLogger.info("Found update v\(release.version, privacy: .public)")
            } else {
                status = userInitiated ? .upToDate : .idle
                if userInitiated {
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(4))
                        guard let self, case .upToDate = self.status else { return }
                        self.status = .idle
                    }
                }
            }
        } catch {
            updateLogger.error("Update check failed: \(error.localizedDescription, privacy: .public)")
            if userInitiated {
                status = .error(error.localizedDescription)
            }
        }
    }

    func installAvailableUpdate() async {
        guard case .available(let info) = status else { return }
        guard ReleaseVerification.isTrustedURL(info.assetURL) else {
            status = .error("更新地址未通过安全校验")
            return
        }

        status = .downloading(info.version)

        do {
            let (dmgData, response) = try await URLSession.shared.data(from: info.assetURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw UpdaterError.httpFailure(http.statusCode)
            }
            guard dmgData.count >= 256 * 1024 else {
                throw UpdaterError.corruptArchive("下载的安装包异常偏小")
            }

            if let checksumURL = info.checksumURL, ReleaseVerification.isTrustedURL(checksumURL),
               let (sumData, sumResp) = try? await URLSession.shared.data(from: checksumURL),
               (sumResp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
               let sumText = String(data: sumData, encoding: .utf8),
               let expected = ReleaseVerification.parseExpectedSHA256(from: sumText, assetName: info.assetName) {
                let actual = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()
                guard actual == expected else {
                    throw UpdaterError.checksumMismatch
                }
            }

            status = .installing(info.version)
            try await Task.detached(priority: .userInitiated) {
                try Self.stageAndLaunchMacOSUpdater(dmgData: dmgData, version: info.version)
            }.value

            NSApplication.shared.terminate(nil)
        } catch {
            updateLogger.error("Update install failed: \(error.localizedDescription, privacy: .public)")
            status = .error(error.localizedDescription)
        }
    }

    private func fetchLatestRelease() async throws -> ReleaseInfo? {
        // 1) github.com/releases/latest JSON (immune to api.github.com 60/hr shared-proxy 403 limit)
        do {
            return try await fetchViaWebJSON()
        } catch {
            // 2) Fallback: follow github.com/releases/latest HTML redirect to /releases/tag/<tag>
            if let redirectResult = try? await fetchViaWebRedirect() {
                return redirectResult
            }
            // 3) Final fallback: api.github.com REST endpoint
            return try await fetchViaAPIJSON()
        }
    }

    private func fetchViaWebRedirect() async throws -> ReleaseInfo? {
        guard let url = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/latest") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "HEAD"
        req.setValue("Firefly/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let finalURL = resp.url?.absoluteString,
              let range = finalURL.range(of: "/releases/tag/") else {
            return nil
        }
        let tag = String(finalURL[range.upperBound...])
            .split(whereSeparator: { $0 == "?" || $0 == "#" || $0 == "/" })
            .first
            .map(String.init) ?? ""
        guard !tag.isEmpty else { return nil }
        guard ReleaseVerification.isNewer(remote: tag, than: currentVersion) else {
            return nil
        }
        return makeReleaseInfo(tag: tag)
    }

    private func makeReleaseInfo(tag: String) -> ReleaseInfo? {
        let cleanedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = SemVer(parsing: cleanedTag)?.description
            ?? cleanedTag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let assetName = ReleaseVerification.defaultAssetName
        guard let assetURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/download/\(cleanedTag)/\(assetName)"),
              let htmlURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/tag/\(cleanedTag)") else {
            return nil
        }
        let checksumURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/download/\(cleanedTag)/SHA256SUMS.txt")
        return ReleaseInfo(
            version: version,
            tag: cleanedTag,
            assetName: assetName,
            assetURL: assetURL,
            checksumURL: checksumURL,
            htmlURL: htmlURL
        )
    }

    private func fetchViaWebJSON() async throws -> ReleaseInfo? {
        guard let url = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/latest") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Firefly/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw UpdaterError.httpFailure(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(GitHubWebRelease.self, from: data)
        guard ReleaseVerification.isNewer(remote: decoded.tagName, than: currentVersion) else {
            return nil
        }

        let tag = decoded.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = SemVer(parsing: tag)?.description ?? tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let assetName = ReleaseVerification.defaultAssetName
        guard let assetURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/download/\(tag)/\(assetName)"),
              let htmlURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/tag/\(tag)") else {
            return nil
        }
        let checksumURL = URL(string: "https://github.com/\(ReleaseVerification.repoSlug)/releases/download/\(tag)/SHA256SUMS.txt")
        return ReleaseInfo(
            version: version,
            tag: tag,
            assetName: assetName,
            assetURL: assetURL,
            checksumURL: checksumURL,
            htmlURL: htmlURL
        )
    }

    private func fetchViaAPIJSON() async throws -> ReleaseInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(ReleaseVerification.repoSlug)/releases/latest") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Firefly/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw UpdaterError.httpFailure(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(GitHubAPIRelease.self, from: data)
        if decoded.draft == true || decoded.prerelease == true {
            return nil
        }
        guard ReleaseVerification.isNewer(remote: decoded.tagName, than: currentVersion) else {
            return nil
        }

        let assets = decoded.assets ?? []
        guard let dmg = assets.first(where: { $0.name.caseInsensitiveCompare(ReleaseVerification.defaultAssetName) == .orderedSame })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
              let assetURL = URL(string: dmg.browserDownloadURL),
              let htmlURL = URL(string: decoded.htmlURL) else {
            throw UpdaterError.noAssetFound
        }
        let checksumURL = assets
            .first(where: { $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame })
            .flatMap { URL(string: $0.browserDownloadURL) }
        let version = SemVer(parsing: decoded.tagName)?.description ?? decoded.tagName
        return ReleaseInfo(
            version: version,
            tag: decoded.tagName,
            assetName: dmg.name,
            assetURL: assetURL,
            checksumURL: checksumURL,
            htmlURL: htmlURL
        )
    }

    private nonisolated static func detectAppBundlePath() -> String {
        var url = Bundle.main.bundleURL
        while url.path != "/" {
            if url.pathExtension == "app" {
                return url.path
            }
            url.deleteLastPathComponent()
        }
        return "/Applications/Firefly.app"
    }

    private nonisolated static func shQuote(_ s: String) -> String {
        "'\(s.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private nonisolated static func stageAndLaunchMacOSUpdater(dmgData: Data, version: String) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let tmp = FileManager.default.temporaryDirectory
        let dmgURL = tmp.appendingPathComponent("firefly-update-\(version)-\(pid).dmg")
        let mountURL = tmp.appendingPathComponent("firefly-mnt-\(pid)")
        let scriptURL = tmp.appendingPathComponent("firefly-apply-\(pid).sh")

        try dmgData.write(to: dmgURL, options: .atomic)
        try FileManager.default.createDirectory(at: mountURL, withIntermediateDirectories: true)

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", "-nobrowse", "-readonly", "-mountpoint", mountURL.path, dmgURL.path]
        attach.standardOutput = FileHandle.nullDevice
        attach.standardError = FileHandle.nullDevice
        try attach.run()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: dmgURL)
            throw UpdaterError.corruptArchive("挂载更新 DMG 失败")
        }

        let stagedBinary = mountURL.appendingPathComponent("Firefly.app/Contents/MacOS/Firefly")
        guard FileManager.default.isExecutableFile(atPath: stagedBinary.path) else {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", "-quiet", mountURL.path]
            try? detach.run()
            detach.waitUntilExit()
            try? FileManager.default.removeItem(at: dmgURL)
            throw UpdaterError.corruptArchive("镜像中未找到有效的 Firefly.app")
        }

        let targetApp = detectAppBundlePath()
        let script = """
        #!/bin/sh
        PID=\(pid)
        TARGET=\(shQuote(targetApp))
        MNT=\(shQuote(mountURL.path))
        DMG=\(shQuote(dmgURL.path))
        SELF=\(shQuote(scriptURL.path))

        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 75 ]; do
          sleep 0.2
          i=$((i + 1))
        done

        BACKUP="${TARGET}.update-bak"
        rm -rf "$BACKUP"
        if [ -d "$TARGET" ]; then
          mv "$TARGET" "$BACKUP" || exit 1
        fi
        if /usr/bin/ditto "$MNT/Firefly.app" "$TARGET"; then
          rm -rf "$BACKUP"
          /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        else
          rm -rf "$TARGET"
          [ -d "$BACKUP" ] && mv "$BACKUP" "$TARGET"
          /usr/bin/hdiutil detach -quiet "$MNT" 2>/dev/null || true
          rm -rf "$MNT" "$DMG" "$SELF"
          exit 1
        fi

        /usr/bin/hdiutil detach -quiet "$MNT" 2>/dev/null || true
        rm -rf "$MNT" "$DMG"
        /usr/bin/open -n "$TARGET"
        rm -f "$SELF"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }
}

enum UpdaterError: Error, LocalizedError {
    case httpFailure(Int)
    case noAssetFound
    case checksumMismatch
    case corruptArchive(String)

    var errorDescription: String? {
        switch self {
        case .httpFailure(let code):
            return "请求 GitHub 失败（HTTP \(code)）"
        case .noAssetFound:
            return "最新版本未包含 macOS 安装包"
        case .checksumMismatch:
            return "安装包 SHA-256 校验未通过"
        case .corruptArchive(let detail):
            return detail
        }
    }
}
