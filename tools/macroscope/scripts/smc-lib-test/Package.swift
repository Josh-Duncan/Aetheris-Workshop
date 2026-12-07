// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "smc-lib-test",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(
            name: "smc-lib-test",
            linkerSettings: [
                .linkedFramework("IOKit"),
            ]
        ),
    ]
)
