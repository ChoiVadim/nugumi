// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Gizmate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Gizmate", targets: ["Gizmate"]),
        // Loaded by /usr/bin/perl, never by Gizmate: see NowPlaying.m.
        .library(name: "GizmateNowPlaying", type: .dynamic, targets: ["GizmateNowPlaying"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.7.0"),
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
        .target(
            name: "GizmateNowPlaying",
            path: "Sources/GizmateNowPlaying",
            publicHeadersPath: ".",
            linkerSettings: [.linkedFramework("Foundation")]
        ),
        .executableTarget(
            name: "Gizmate",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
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
