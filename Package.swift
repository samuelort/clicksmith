// swift-tools-version: 5.9
import PackageDescription

// Core and engine are checked with Swift 6's complete concurrency rules (CI turns every warning
// into an error). The package stays on tools 5.9 so Macs with older Command Line Tools can
// still build from source; the app target moves over once its UI work settles.
let strictConcurrency: [SwiftSetting] = [.unsafeFlags(["-strict-concurrency=complete"])]

let package = Package(
    name: "Clicksmith",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Clicksmith", targets: ["Clicksmith"]),
        .executable(name: "ClicksmithEngine", targets: ["ClicksmithEngine"]),
        .executable(name: "ClicksmithSelfTest", targets: ["ClicksmithSelfTest"])
    ],
    dependencies: [
        // 3.0: in-app updates for the settings app only. The engine never links it.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        // Pure logic shared by the app and the engine. No UI, no IOKit.
        .target(name: "ClicksmithCore", swiftSettings: strictConcurrency),
        // Background input engine (LaunchAgent). Owns all input permissions.
        .executableTarget(name: "ClicksmithEngine", dependencies: ["ClicksmithCore"], swiftSettings: strictConcurrency),
        // AppKit-hosted settings app + menu bar item. Never touches the input path.
        // Sparkle.framework is copied into Contents/Frameworks by scripts/lib/build-steps.sh.
        .executableTarget(name: "Clicksmith",
                          dependencies: ["ClicksmithCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // XCTest-free test runner, so Command Line Tools-only Macs can verify the core.
        .executableTarget(name: "ClicksmithSelfTest", dependencies: ["ClicksmithCore"]),
        .testTarget(name: "ClicksmithCoreTests", dependencies: ["ClicksmithCore"], resources: [.copy("Fixtures")]),
        // Engine pieces that run without devices or permissions (the input thread).
        .testTarget(name: "ClicksmithEngineTests", dependencies: ["ClicksmithEngine"])
    ]
)
