// swift-tools-version: 6.0
import PackageDescription

// The shared layers: design system, domain, data access and the feature interfaces.
let package = Package(
    name: "Core",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "Utilities", targets: ["Utilities"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "Networking", targets: ["Networking"]),
        .library(name: "Persistence", targets: ["Persistence"]),
        .library(name: "CartInterface", targets: ["CartInterface"]),
        .library(name: "ProfileInterface", targets: ["ProfileInterface"]),
    ],
    targets: [
        .target(name: "Utilities"),
        .target(name: "DesignSystem", dependencies: ["Utilities"]),
        // ROT: the domain layer reaches up into data access ("just this once").
        .target(name: "Domain", dependencies: ["Utilities", "Persistence"]),
        .target(name: "Networking", dependencies: ["Utilities"]),
        .target(name: "Persistence", dependencies: ["Utilities"]),
        .target(name: "CartInterface", dependencies: ["Domain"]),
        .target(name: "ProfileInterface", dependencies: ["Domain"]),
    ]
)
