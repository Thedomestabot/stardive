// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhoneAgent",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PhoneAgent", targets: ["PhoneAgent"])],
    dependencies: [.package(path: "../StardiveProtocol")],
    targets: [
        .target(name: "PhoneAgent", dependencies: ["StardiveProtocol"]),
        .testTarget(name: "PhoneAgentTests", dependencies: ["PhoneAgent", "StardiveProtocol"]),
    ],
    swiftLanguageModes: [.v5]
)
