// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Piper",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Piper", targets: ["Piper"])],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.2")
    ],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),

        // Bottom modules. These add no dependency on another Piper module.
        .target(name: "PiperCore", dependencies: ["Yams"], path: "Sources/Modules/PiperCore"),
        .target(name: "PiperDatabase", dependencies: ["CSQLite"], path: "Sources/Modules/PiperDatabase"),

        // Middle modules.
        .target(name: "Notes", dependencies: ["PiperCore", "PiperDatabase"], path: "Sources/Modules/Notes"),
        .target(name: "Vault", dependencies: ["PiperCore", "Yams"], path: "Sources/Modules/Vault"),
        .target(name: "Agents", dependencies: ["PiperCore"], path: "Sources/Modules/Agents"),
        .target(name: "History", dependencies: ["PiperCore", "CSQLite"], path: "Sources/Modules/History"),
        .target(name: "Feeds", dependencies: ["PiperCore", "PiperDatabase"], path: "Sources/Modules/Feeds", exclude: ["RSParser/README.md"]),

        // Application target.
        .executableTarget(name: "Piper", dependencies: [
            "Yams",
            "PiperCore", "PiperDatabase", "Notes", "Vault", "Agents", "History", "Feeds"
        ], resources: [.process("Resources")]),

        .testTarget(name: "PiperTests", dependencies: ["Piper"]),
        .testTarget(name: "NotesTests", dependencies: ["Notes", "PiperDatabase"], path: "Tests/NotesTests"),
        .testTarget(name: "AgentsTests", dependencies: ["Agents"], path: "Tests/AgentsTests"),
        .testTarget(name: "HistoryTests", dependencies: ["History", "CSQLite"], path: "Tests/HistoryTests"),
        .testTarget(name: "FeedsTests", dependencies: ["Feeds", "PiperDatabase"], path: "Tests/FeedsTests",
                    resources: [.copy("Resources")]),
        .testTarget(name: "VaultTests", dependencies: ["Vault"], path: "Tests/VaultTests"),
        .testTarget(name: "PiperCoreTests", dependencies: ["PiperCore"], path: "Tests/PiperCoreTests"),
        .testTarget(name: "PiperDatabaseTests", dependencies: ["PiperDatabase", "CSQLite"], path: "Tests/PiperDatabaseTests")
    ],
    swiftLanguageModes: [.v5]
)
