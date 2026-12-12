// swift-tools-version: 5.9
// Clean layered app: every import is declared and only points downward.
import PackageDescription

let package = Package(
    name: "Layered",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "App", targets: ["App"])],
    targets: [
        .target(name: "App", dependencies: ["SearchFeature", "ProfileFeature"]),
        .target(name: "SearchFeature", dependencies: ["SearchInterface", "ProfileInterface", "DesignSystem"]),
        .target(name: "ProfileFeature", dependencies: ["ProfileInterface", "DesignSystem"]),
        .target(name: "SearchInterface", dependencies: ["Domain"]),
        .target(name: "ProfileInterface", dependencies: ["Domain"]),
        .target(name: "Domain"),
        .target(name: "Networking", dependencies: ["Domain"]),
        .target(name: "DesignSystem"),
        .testTarget(name: "SearchFeatureTests", dependencies: ["SearchFeature"]),
    ]
)
