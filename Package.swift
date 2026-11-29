// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ta-lib-swift",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "TALib", targets: ["TALib"])],
    targets: [
        .target(name: "TALib"),
        .testTarget(name: "TALibTests", dependencies: ["TALib"]),
    ]
)
