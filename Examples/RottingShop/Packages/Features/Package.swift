// swift-tools-version: 6.0
import PackageDescription

// One module per screen. Features are supposed to talk to each other only through
// the *Interface modules in Core.
let package = Package(
    name: "Features",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "HomeFeature", targets: ["HomeFeature"]),
        .library(name: "SearchFeature", targets: ["SearchFeature"]),
        .library(name: "CartFeature", targets: ["CartFeature"]),
        .library(name: "CheckoutFeature", targets: ["CheckoutFeature"]),
        .library(name: "ProfileFeature", targets: ["ProfileFeature"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(name: "HomeFeature", dependencies: [
            .product(name: "CartInterface", package: "Core"),
            .product(name: "DesignSystem", package: "Core"),
            .product(name: "Domain", package: "Core"),
            .product(name: "Utilities", package: "Core"),
        ]),
        .target(name: "SearchFeature", dependencies: [
            // ROT: a feature depending on another feature directly.
            "ProfileFeature",
            .product(name: "DesignSystem", package: "Core"),
            .product(name: "Domain", package: "Core"),
            .product(name: "Networking", package: "Core"),
            .product(name: "Utilities", package: "Core"),
        ]),
        .target(name: "CartFeature", dependencies: [
            // Known and accepted for now: see the exception in strata.yml.
            "CheckoutFeature",
            .product(name: "CartInterface", package: "Core"),
            .product(name: "DesignSystem", package: "Core"),
            .product(name: "Domain", package: "Core"),
            .product(name: "Utilities", package: "Core"),
        ]),
        .target(name: "CheckoutFeature", dependencies: [
            // ROT: CheckoutFeature imports Networking without declaring it. It builds
            // only because SearchFeature and ProfileFeature declare Networking, so it
            // happens to be built first.
            .product(name: "DesignSystem", package: "Core"),
            .product(name: "Domain", package: "Core"),
            .product(name: "Utilities", package: "Core"),
        ]),
        .target(name: "ProfileFeature", dependencies: [
            .product(name: "ProfileInterface", package: "Core"),
            .product(name: "DesignSystem", package: "Core"),
            .product(name: "Domain", package: "Core"),
            // ROT: declared, never imported. Left over from a refactor.
            .product(name: "Networking", package: "Core"),
            .product(name: "Utilities", package: "Core"),
        ]),
    ]
)
