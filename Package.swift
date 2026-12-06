// swift-tools-version:5.9
// The Swift port lives in swift/. This manifest sits at the repository root
// so SwiftPM can use this repository directly; Swift releases share the npm
// package's tags (v3.3.0 and later).
import PackageDescription

let package = Package(
    name: "Base32Key",
    platforms: [.macOS(.v10_15), .iOS(.v13), .tvOS(.v13), .watchOS(.v6), .visionOS(.v1)],
    products: [
        .library(name: "Base32Key", targets: ["Base32Key"]),
    ],
    dependencies: [
        // HMAC-SHA256 comes from CryptoKit on Apple platforms and from
        // swift-crypto (the same API) elsewhere.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"),
    ],
    targets: [
        .target(
            name: "Base32Key",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux, .android, .windows, .wasi])),
            ],
            path: "swift/Sources/Base32Key"
        ),
        .testTarget(
            name: "Base32KeyTests",
            dependencies: ["Base32Key"],
            path: "swift/Tests/Base32KeyTests"
        ),
    ]
)
