// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "network-validation",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "network-validation", targets: ["NetworkValidation"]),
    ],
    targets: [
        .executableTarget(
            name: "NetworkValidation",
            path: "Sources/NetworkValidation",
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "NetworkValidationTests",
            dependencies: ["NetworkValidation"],
            path: "Tests/NetworkValidationTests"
        ),
    ]
)
