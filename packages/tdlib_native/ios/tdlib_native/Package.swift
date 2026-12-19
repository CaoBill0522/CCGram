// swift-tools-version: 5.9
import PackageDescription

// TDLib itself comes from the prebuilt XCFramework published by Swiftgram/TDLibFramework.
// To upgrade TDLib, bump the version below (tags look like "<tdlib version>-<commit>").
let package = Package(
    name: "tdlib_native",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "tdlib-native", targets: ["tdlib_native"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(url: "https://github.com/Swiftgram/TDLibFramework", exact: "1.8.70-23383aef"),
    ],
    targets: [
        .target(
            name: "tdlib_native",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "TDLibFramework", package: "TDLibFramework"),
                "webm_sticker",
                "warp_bridge",
                "CCGramCalls",
            ]
        ),
        // Telegram's call library (tgcalls, LGPL v3) with CCGram's own Objective-C
        // face, as a dynamic framework. Built by tool/build_call_engine.sh.
        .binaryTarget(name: "CCGramCalls", path: "Frameworks/CCGramCalls.xcframework"),
        // Decoder for video stickers (WebM / VP9 with transparency), which iOS cannot
        // play by itself.
        .target(
            name: "webm_sticker",
            dependencies: ["vpx"],
            // The static library inside the XCFramework is not linked into the app
            // just by being a dependency; this asks for it by name.
            linkerSettings: [.linkedLibrary("vpx")]
        ),
        // Google's libvpx, VP9 decoder only. Built by tool/build_libvpx.sh.
        .binaryTarget(name: "vpx", path: "Frameworks/vpx.xcframework"),
        // The Cloudflare WARP tunnel (native/warp, Go): a static library, linked by
        // name for the same reason as vpx, with what Go's runtime needs of the system.
        .target(
            name: "warp_bridge",
            dependencies: ["ccgwarp"],
            linkerSettings: [
                .linkedLibrary("ccgwarp"),
                .linkedLibrary("resolv"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
            ]
        ),
        // Built by tool/build_warp.sh.
        .binaryTarget(name: "ccgwarp", path: "Frameworks/ccgwarp.xcframework"),
    ]
)
