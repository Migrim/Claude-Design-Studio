// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DesignStudio",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4")   // in-app updates
    ],
    targets: [
        .executableTarget(name: "DesignStudio", dependencies: [.product(name: "Sparkle", package: "Sparkle")],
                          path: "Sources/DesignStudio",
                          swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
