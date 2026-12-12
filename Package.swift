// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Tocsin",
    platforms: [.macOS(.v14)],
    targets: [
        // Logique sans interface : stockage, API, archivage, règles, liens.
        .target(
            name: "TocsinCore",
            linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("z")]
        ),
        // Application macOS (SwiftUI).
        .executableTarget(name: "Tocsin", dependencies: ["TocsinCore"]),
        // Tests exécutables (XCTest n'est pas fourni par les Command Line Tools seuls).
        .executableTarget(name: "tocsin-selftest", dependencies: ["TocsinCore"]),
    ]
)
