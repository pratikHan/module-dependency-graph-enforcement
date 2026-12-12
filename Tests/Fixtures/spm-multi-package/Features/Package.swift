// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Features",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "SearchFeature", targets: ["SearchFeature"]),
        .library(name: "ProfileFeature", targets: ["ProfileFeature"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(name: "SearchFeature", dependencies: [.product(name: "Domain", package: "Core")]),
        .target(name: "ProfileFeature", dependencies: [.product(name: "CoreKit", package: "Core")]),
    ]
)
