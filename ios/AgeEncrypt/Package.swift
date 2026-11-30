// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AgeEncrypt",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "AgeEncrypt", targets: ["AgeEncrypt"]),
    ],
    targets: [
        // Encrypt-only age v1 implementation. Shipped in the iOS app.
        .target(name: "AgeEncrypt"),

        // Deterministic randomness for known-answer tests. Never linked into the app.
        .target(
            name: "AgeEncryptTestSupport",
            dependencies: ["AgeEncrypt"]
        ),

        // Command-line wrapper used by the interop harness. Never shipped.
        .executableTarget(
            name: "ageenc",
            dependencies: ["AgeEncrypt", "AgeEncryptTestSupport"]
        ),

        .testTarget(
            name: "AgeEncryptTests",
            dependencies: ["AgeEncrypt", "AgeEncryptTestSupport"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
