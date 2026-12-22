// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QuickShotGuideKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "QuickShotGuideKit", targets: ["QuickShotGuideKit"]),
    ],
    targets: [
        .target(
            name: "QuickShotGuideKit",
            resources: [.copy("Resources/Fonts")]
        ),
        .testTarget(
            name: "QuickShotGuideKitTests",
            dependencies: ["QuickShotGuideKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
