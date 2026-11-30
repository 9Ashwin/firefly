import Foundation

public struct SemVer: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".")
        guard parts.count >= 2,
              let major = Int(parts[0]),
              let minor = Int(parts[1]) else {
            return nil
        }
        let patch = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }
}

public struct ReleaseInfo: Equatable, Sendable {
    public let version: String
    public let tag: String
    public let assetName: String
    public let assetURL: URL
    public let checksumURL: URL?
    public let htmlURL: URL

    public init(
        version: String,
        tag: String,
        assetName: String,
        assetURL: URL,
        checksumURL: URL?,
        htmlURL: URL
    ) {
        self.version = version
        self.tag = tag
        self.assetName = assetName
        self.assetURL = assetURL
        self.checksumURL = checksumURL
        self.htmlURL = htmlURL
    }
}

public enum ReleaseVerification {
    public static let repoSlug = "9Ashwin/firefly"
    public static let defaultAssetName = "Firefly-macOS-Universal.dmg"

    public static func isNewer(remote: String, than current: String) -> Bool {
        guard let r = SemVer(parsing: remote), let c = SemVer(parsing: current) else {
            return false
        }
        return r > c
    }

    public static func isTrustedURL(_ url: URL) -> Bool {
        let s = url.absoluteString
        return s.hasPrefix("https://github.com/\(repoSlug)/releases/")
            || s.hasPrefix("https://objects.githubusercontent.com/")
            || s.hasPrefix("https://release-assets.githubusercontent.com/")
    }

    public static func parseExpectedSHA256(from text: String, assetName: String) -> String? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let parts = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0]).lowercased()
            let file = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if file == assetName && hash.count == 64 {
                return hash
            }
        }
        return nil
    }
}
