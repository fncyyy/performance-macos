// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Performance",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Performance", targets: ["PerformanceApp"]),
        .executable(name: "performance-probe", targets: ["performance-probe"]),
    ],
    targets: [
        // Pure logic. Never reads the system, so tests can replay any situation.
        .target(name: "PerformanceCore"),
        // Every system call lives here.
        .target(
            name: "PerformanceSystem",
            dependencies: ["PerformanceCore"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Saves history to a local SQLite file and runs incident detection.
        .target(
            name: "PerformanceHistory",
            dependencies: ["PerformanceCore"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "PerformanceApp", dependencies: ["PerformanceCore", "PerformanceSystem", "PerformanceHistory"]),
        .executableTarget(name: "performance-probe", dependencies: ["PerformanceCore", "PerformanceSystem"]),
        .testTarget(name: "PerformanceAppTests", dependencies: ["PerformanceApp"]),
        .testTarget(name: "PerformanceCoreTests", dependencies: ["PerformanceCore"]),
        .testTarget(name: "PerformanceHistoryTests", dependencies: ["PerformanceHistory"]),
        .testTarget(name: "PerformanceSystemTests", dependencies: ["PerformanceSystem"]),
    ]
)
