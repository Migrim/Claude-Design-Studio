// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DesignStudio",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "DesignStudio", path: "Sources/DesignStudio",
                          swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
