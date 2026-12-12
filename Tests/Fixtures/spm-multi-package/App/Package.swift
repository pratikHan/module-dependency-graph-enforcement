// swift-tools-version: 5.9
// The app package: depends on local packages by path and on one remote package.
// Strata reads this without fetching Alamofire.
import PackageDescription

let package = Package(
    name: "App",
    platforms: [.iOS(.v16), .macOS(.v13)],
    dependencies: [
        .package(path: "../Features"),
        .package(path: "../Core"),
        .package(url: "https://github.com/Alamofire/Alamofire", from: "5.9.0"),
    ],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [
                .product(name: "SearchFeature", package: "Features"),
                .product(name: "ProfileFeature", package: "Features"),
                .product(name: "Networking", package: "Core"),
                "Alamofire",
                "AppSupport",
            ],
            path: "AppSources/Main"
        ),
        .target(name: "AppSupport", path: "AppSources/Support"),
    ]
)
