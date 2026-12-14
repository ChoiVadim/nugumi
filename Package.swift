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
        .library(name: "GizmateNowPlaying", type: .dynamic, targets: ["GizmateNowPlaying"]),
        // The fan writer sensors.setFan installs as root once (Sources/GizmateFan).
        .executable(name: "gizmate-fan", targets: ["GizmateFan"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.7.0"),
        // The drag-into-System-Settings guide (MIT): dims the screen but the list and
        // docks Gizmate's icon beside it. Exact, because it is young and moves fast.
        .package(url: "https://github.com/fcjr/PermissionGuide.git", exact: "0.1.1"),
        // Telegram's own client library (TDLib) as an xcframework, OpenSSL inside: gizmate.telegram.
        .package(url: "https://github.com/Swiftgram/TDLibFramework.git", exact: "1.8.71-96f502d3"),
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
            name: "GizmateFan",
            path: "Sources/GizmateFan",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "Gizmate",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "PermissionGuide", package: "PermissionGuide"),
                .product(name: "TDLibFramework", package: "TDLibFramework"),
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
            dependencies: ["Gizmate", .product(name: "TDLibFramework", package: "TDLibFramework")]
        )
    ],
    swiftLanguageModes: [.v5]
)
