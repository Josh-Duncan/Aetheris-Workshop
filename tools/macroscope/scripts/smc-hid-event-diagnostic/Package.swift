// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "smc-hid-event-diagnostic",
    platforms: [.macOS(.v27)],
    targets: [
        .target(
            name: "CIOHIDShim",
            path: "IOHIDShim",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "smc-hid-event-diagnostic",
            dependencies: ["CIOHIDShim"],
            linkerSettings: [
                .linkedFramework("IOKit"),
            ]
        ),
    ]
)
