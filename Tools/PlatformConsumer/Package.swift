// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlatformConsumer",
    platforms: [.iOS(.v16), .macOS(.v13)],
    dependencies: [.package(path: "../ta-lib-swift")],
    targets: [
        .executableTarget(
            name: "PlatformConsumer",
            dependencies: [.product(name: "TALib", package: "ta-lib-swift")]
        ),
    ]
)
