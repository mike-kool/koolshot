// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "koolShot",
    platforms: [.macOS("15.0")],
    targets: [.executableTarget(name: "koolShot", path: "Sources/koolShot")]
)
