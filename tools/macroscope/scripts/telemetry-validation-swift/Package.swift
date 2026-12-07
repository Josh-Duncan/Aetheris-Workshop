// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "telemetry-validation-swift",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "telemetry-validation-swift", targets: ["TelemetryValidation"]),
    ],
    targets: [
        .executableTarget(
            name: "TelemetryValidation",
            path: "Sources/TelemetryValidation",
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "TelemetryValidationTests",
            dependencies: ["TelemetryValidation"],
            path: "Tests/TelemetryValidationTests"
        ),
    ]
)
