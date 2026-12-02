// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Gizmate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Gizmate", targets: ["Gizmate"])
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
                "CSQLCipher"
            ],
            resources: [
                .process("Resources"),
                // Folders kept whole: every shipped gizmo has its own index.html.
                .copy("WebGizmos")
            ]
        ),
        .testTarget(
            name: "GizmateTests",
            dependencies: ["Gizmate"]
        )
    ],
    swiftLanguageModes: [.v5]
)
