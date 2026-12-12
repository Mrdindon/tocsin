// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Tocsin",
    platforms: [.macOS(.v14)],
    targets: [
        // UI-free logic: storage, API, archiving, rules, links.
        .target(
            name: "TocsinCore",
            linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("z")]
        ),
        // macOS application (SwiftUI).
        .executableTarget(name: "Tocsin", dependencies: ["TocsinCore"]),
        // Executable tests (XCTest is not shipped with the Command Line Tools alone).
        .executableTarget(name: "tocsin-selftest", dependencies: ["TocsinCore"]),
    ]
)
