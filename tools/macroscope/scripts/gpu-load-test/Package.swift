// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "gpu-load-test",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(
            name: "gpu-load-test",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        )
    ]
)
