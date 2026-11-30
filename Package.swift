// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Firefly",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FireflyCore", targets: ["FireflyCore"]),
        .executable(name: "Firefly", targets: ["Firefly"])
    ],
    targets: [
        .target(
            name: "FireflyCore",
            path: "Sources/FireflyCore"
        ),
        .executableTarget(
            name: "Firefly",
            dependencies: ["FireflyCore"],
            path: "Sources/Firefly"
        ),
        .executableTarget(
            name: "FireflySelfTest",
            dependencies: ["FireflyCore"],
            path: "Sources/FireflySelfTest"
        )
    ]
)
