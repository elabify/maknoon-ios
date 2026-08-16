// swift-tools-version: 6.2
//
// 6.2 rather than 6.0 because `.iOS(.v26)` only exists from PackageDescription
// 6.2. Spelling the floor as the string "26.0" would compile under 6.0 and is
// the usual workaround, and it is not used here: the enum case is the one the
// toolchain checks, so a wrong string would be accepted and silently ignored.

import PackageDescription

// The embeddable Maknoon SDK for iOS.
//
// ONE product, and ONE module behind it. Both halves are deliberate, and the
// second is the result of testing a design rather than reasoning about it.
//
// The plan for this package put the engine in a SEPARATE target that the product
// did not export, on the understanding that a consumer then could not reach it.
// That is false. Swift module search paths are transitive, so a consumer of the
// `MaknoonSDK` product can `import MusnadEngine` and use its public types. It
// was checked with a throwaway package depending on this one by path: the import
// resolved and `Keccak256.hash` was callable. An unexported target hides a module
// from the product list and from nothing else.
//
// So the engine lives inside the `MaknoonSDK` module, under `Engine/`, with its
// declarations `internal`. That gets the property the separate target was meant
// to provide, and a stronger one: the compiler now rejects any PUBLIC facade
// signature that mentions an engine type, at the declaration, in this package's
// own build. There is no engine module for anyone to import because there is no
// engine module.
//
// `internal` is load-bearing here only because nothing outside the module needs
// the engine. Where a host consumes engine types directly that is not true, and
// the boundary has to be enforced on the source instead.
//
// `EmbedApiExercise` is the compile gate: it depends only on the product, so it
// can name the public surface and cannot name anything internal.
//
// Platforms: iOS 26 is the floor (CryptoKit's native ML-DSA-65, ADR-0066).
// macOS 15 is declared so `swift build` and `swift test` run in CI without a
// simulator; every macOS-hostile API is behind `#if canImport(...)`.
//
// There are NO binary dependencies, which is worth stating because the five Rust
// cores (Ledger btc/eth/sol/tron, Trezor) are what a reader expects to find
// here. Nothing this package implements needs them, and a `binaryTarget` whose
// URL is not published yet would make the package unresolvable from a clean
// checkout for no gain. They arrive with `MaknoonHardware`; see
// an internal design decision and
// scripts/package-ios-core-xcframeworks.sh.
let package = Package(
    name: "MaknoonSDK",
    platforms: [
        .iOS(.v26),
        .macOS(.v15),
    ],
    products: [
        .library(name: "MaknoonSDK", targets: ["MaknoonSDK"]),
    ],
    targets: [
        .target(
            name: "MaknoonSDK",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // Compile gate, not a test. Carries no assertions on purpose: the value
        // is entirely in whether it builds.
        .target(
            name: "EmbedApiExercise",
            dependencies: ["MaknoonSDK"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        .testTarget(
            name: "MaknoonSDKTests",
            dependencies: ["MaknoonSDK"]
        ),
    ]
)
