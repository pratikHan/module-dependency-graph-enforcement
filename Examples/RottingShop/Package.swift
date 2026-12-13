// swift-tools-version: 6.0
import PackageDescription

// The app shell: composes the features into one executable.
let package = Package(
    name: "RottingShop",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        .package(path: "Packages/Core"),
        .package(path: "Packages/Features"),
    ],
    targets: [
        .executableTarget(name: "App", dependencies: [
            .product(name: "HomeFeature", package: "Features"),
            .product(name: "SearchFeature", package: "Features"),
            .product(name: "CartFeature", package: "Features"),
            .product(name: "ProfileFeature", package: "Features"),
            .product(name: "Utilities", package: "Core"),
        ]),
    ]
)
