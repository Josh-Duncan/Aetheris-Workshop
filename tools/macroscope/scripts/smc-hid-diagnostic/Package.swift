// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "smc-hid-diagnostic",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(
            name: "smc-hid-diagnostic",
            linkerSettings: [
                .linkedFramework("IOKit"),
            ]
        ),
    ]
)
