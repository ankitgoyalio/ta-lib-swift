// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TALibRegression",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "ta-lib-swift", path: "../..")],
    targets: [
        .executableTarget(
            name: "SwiftBenchmark",
            dependencies: [.product(name: "TALib", package: "ta-lib-swift")]
        ),
        .executableTarget(
            name: "SwiftServer",
            dependencies: [.product(name: "TALib", package: "ta-lib-swift")]
        ),
    ]
)
