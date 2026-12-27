// swift-tools-version: 6.0
import PackageDescription

// The Rust staticlib must be built first: `cargo build --release` (or `make`).
// Run `swift build` from the repo root so the archive path resolves.
let package = Package(
    name: "TokenBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "crosscheck-harness", targets: ["CrossCheckHarness"]),
    ],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        ),
        .target(name: "CTB", path: "Sources/CTB"),
        .target(
            name: "TokenBarCore",
            dependencies: ["CTB"],
            path: "Sources/TokenBarCore"
        ),
        .executableTarget(
            name: "TokenBar",
            dependencies: ["TokenBarCore", "Sparkle"],
            path: "Sources/TokenBar",
            resources: [
                .copy("Resources/agent-icons"),
                .copy("Resources/brandmark.pdf"),
                .copy("Resources/anim-cat2"),
                .copy("Resources/anim-cat2-light"),
                .copy("Resources/anim-parrot"),
                .copy("Resources/anim-parrot-light"),
                .copy("Resources/anim-meter0"),
                .copy("Resources/anim-meter0-light"),
                .copy("Resources/anim-meter1"),
                .copy("Resources/anim-meter1-light"),
                .copy("Resources/anim-meter2"),
                .copy("Resources/anim-meter2-light"),
                .copy("Resources/anim-meter3"),
                .copy("Resources/anim-meter3-light"),
                .copy("Resources/third-party"),
                // Keep the .lproj directories at the package resource-bundle
                // root so direct `swift run` can stage them beside the
                // executable for Bundle.main/SwiftUI lookup.
                .copy("Resources/Localizations/en.lproj"),
                .copy("Resources/Localizations/zh-Hans.lproj"),
                .copy("Resources/Localizations/zh-Hant.lproj"),
            ],
            linkerSettings: rustLinkerSettings + [
                // SwiftPM also supplies @loader_path for the bare executable.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // Swift↔C# fixture cross-check harness. Depends on TokenBarCore (which
        // links the Rust staticlib), so it needs the same rustLinkerSettings.
        // Format.swift is symlinked in from Sources/TokenBar so the harness
        // compiles the exact shipping formatter source, not a reimplementation.
        .executableTarget(
            name: "CrossCheckHarness",
            dependencies: ["TokenBarCore"],
            path: "Sources/CrossCheckHarness",
            linkerSettings: rustLinkerSettings
        ),
    ]
)

var rustLinkerSettings: [LinkerSetting] {
    [
        // Darwin's -l lookup prefers the adjacent cdylib. Link the archive
        // explicitly so the app has no runtime dependency on the build tree.
        .unsafeFlags(["-Xlinker", "target/release/libtb_core_ffi.a"]),
        .linkedFramework("Security"),
        .linkedFramework("SystemConfiguration"),
        .linkedFramework("CoreFoundation"),
        .linkedLibrary("c++"),
        .linkedLibrary("resolv"),
    ]
}
