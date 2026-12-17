// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Oversight",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Oversight", path: "Sources/Oversight")
    ]
)
