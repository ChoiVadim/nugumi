// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Gizmate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Gizmate", targets: ["Gizmate"]),
        .executable(name: "GizmateToolWorker", targets: ["GizmateToolWorker"]),
        // `gizmo`, not `gizmate`: the default filesystem is case-insensitive and
        // the app binary is `Gizmate` in the same directory.
        .executable(name: "gizmo", targets: ["GizmoCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.7.0"),
        // The terminal Home runs Claude Code or Codex in (~/Gizmos).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", .upToNextMinor(from: "1.18.0"))
    ],
    targets: [
        .target(
            name: "CSQLCipher",
            path: "Sources/CSQLCipher",
            publicHeadersPath: "include",
            cSettings: [
                .define("SQLITE_HAS_CODEC"),
                .define("SQLCIPHER_CRYPTO_CC"),
                .define("SQLITE_EXTRA_INIT", to: "sqlcipher_extra_init"),
                .define("SQLITE_EXTRA_SHUTDOWN", to: "sqlcipher_extra_shutdown"),
                .define("SQLITE_TEMP_STORE", to: "2"),
                .define("NDEBUG"),
                .headerSearchPath("include")
            ],
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "Gizmate",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                "CSQLCipher",
                "GizmateToolAgentCore",
                "GizmateToolIPC"
            ],
            resources: [
                .process("Resources"),
                // Folders kept whole: every shipped gizmo has its own index.html.
                .copy("WebGizmos")
            ]
        ),
        .target(name: "GizmateToolIPC"),
        .target(name: "GizmateToolAgentCore"),
        .target(
            name: "CToolSandbox",
            path: "Sources/CToolSandbox",
            publicHeadersPath: "include"
        ),
        .target(
            name: "GizmateToolWorkerCore",
            dependencies: [
                "CToolSandbox",
                "GizmateToolIPC"
            ]
        ),
        .executableTarget(
            name: "GizmateToolWorker",
            dependencies: [
                "GizmateToolIPC",
                "GizmateToolWorkerCore"
            ],
            resources: [.copy("Resources/tool_worker_probe.py")]
        ),
        // The stdio shim harnesses spawn for the in-app MCP server. Foundation
        // only, so a harness session costs one tiny process, not an AppKit one.
        .executableTarget(name: "GizmoCLI"),
        .testTarget(
            name: "GizmateTests",
            dependencies: ["Gizmate"]
        ),
        .testTarget(
            name: "GizmateToolIPCTests",
            dependencies: ["GizmateToolIPC"]
        ),
        .testTarget(
            name: "GizmateToolAgentCoreTests",
            dependencies: ["GizmateToolAgentCore"]
        ),
        .testTarget(
            name: "GizmateToolWorkerCoreTests",
            dependencies: [
                "CToolSandbox",
                "GizmateToolWorkerCore",
                "GizmateToolIPC"
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
