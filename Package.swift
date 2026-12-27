// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [
    .library(name: "SmokeOSCore", targets: ["SmokeOSCore"]),
    .executable(name: "smoke", targets: ["smoke"]),
]

var targets: [Target] = [
    .target(
        name: "SmokeOSCore",
        path: "Sources/SmokeOSCore"
    ),
    .executableTarget(
        name: "smoke",
        dependencies: ["SmokeOSCore"],
        path: "Sources/smoke"
    ),
    .testTarget(
        name: "SmokeOSCoreTests",
        dependencies: ["SmokeOSCore"],
        path: "Tests/SmokeOSCoreTests"
    ),
]

#if os(macOS)
products.append(.executable(name: "smokeOS", targets: ["SmokeOSMac"]))
targets.append(
    .executableTarget(
        name: "SmokeOSMac",
        dependencies: ["SmokeOSCore"],
        path: "Sources/SmokeOSMac",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("SwiftUI"),
            .linkedFramework("AVFoundation"),
            .linkedFramework("Speech"),
            .linkedFramework("Security"),
            .linkedFramework("ServiceManagement"),
            .linkedFramework("Network"),
            .linkedFramework("CryptoKit"),
            .linkedFramework("UserNotifications"),
        ]
    )
)
targets.append(.testTarget(name: "SmokeOSMacTests", dependencies: ["SmokeOSMac", "SmokeOSCore"]))
#endif

let package = Package(
    name: "smokeOS",
    platforms: [
        .macOS(.v14),
    ],
    products: products,
    targets: targets
)