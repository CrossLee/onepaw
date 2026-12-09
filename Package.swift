// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "crosstool",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CrossToolCore",
            targets: ["CrossToolCore"]
        ),
        .library(
            name: "CopyPathServiceKit",
            targets: ["CopyPathServiceKit"]
        ),
        .executable(
            name: "CrossToolApp",
            targets: ["CrossToolApp"]
        ),
        .executable(
            name: "CopyPathServiceHelper",
            targets: ["CopyPathServiceHelper"]
        )
    ],
    targets: [
        .target(
            name: "CrossToolCore"
        ),
        .target(
            name: "CopyPathServiceKit"
        ),
        .executableTarget(
            name: "CrossToolApp",
            dependencies: ["CrossToolCore", "CopyPathServiceKit"],
            resources: [
                .copy("Resources/Web")
            ]
        ),
        .executableTarget(
            name: "CopyPathServiceHelper",
            dependencies: ["CopyPathServiceKit"]
        ),
        .testTarget(
            name: "CrossToolCoreTests",
            dependencies: ["CrossToolCore"]
        ),
        .testTarget(
            name: "CrossToolAppTests",
            dependencies: ["CrossToolApp", "CopyPathServiceKit"]
        )
    ],
    swiftLanguageModes: [.v5]
)
