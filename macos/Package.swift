// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-slides",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Fast also in a debug build: drawing and packing are what takes time
        .target(name: "SlidesCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "NovrinSlides", dependencies: [
            "SlidesCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "SlidesCoreTests", dependencies: ["SlidesCore"]),
        .testTarget(name: "NovrinSlidesTests", dependencies: ["NovrinSlides", "SlidesCore"]),
    ],
    swiftLanguageModes: [.v6]
)
