// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgyQuota",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AgyQuotaCore", targets: ["AgyQuotaCore"]),
        .executable(name: "AgyQuota", targets: ["AgyQuota"])
    ],
    targets: [
        .target(
            name: "AgyQuotaCore",
            path: "Sources/AgyQuotaCore"
        ),
        .executableTarget(
            name: "AgyQuota",
            dependencies: ["AgyQuotaCore"],
            path: "Sources/AgyQuota"
        ),
        .executableTarget(
            name: "AgyQuotaSelfTest",
            dependencies: ["AgyQuotaCore"],
            path: "Sources/AgyQuotaSelfTest"
        )
    ]
)
