// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Launchpad",
    defaultLocalization: "ja",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Launchpad", targets: ["Launchpad"])
    ],
    targets: [
        .executableTarget(
            name: "Launchpad",
            path: "Sources/Launchpad",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
