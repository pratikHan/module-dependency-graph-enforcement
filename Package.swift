// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Strata",
    // macOS 14: required by XcodeProj 9.17+, the first version to read Xcode 27's project.xcproj format.
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "strata", targets: ["StrataCLI"]),
        .library(name: "StrataCore", targets: ["StrataCore"]),
        .library(name: "StrataSPM", targets: ["StrataSPM"]),
        .library(name: "StrataImports", targets: ["StrataImports"]),
        .library(name: "StrataProject", targets: ["StrataProject"]),
        .library(name: "StrataXcode", targets: ["StrataXcode"]),
        .library(name: "StrataRules", targets: ["StrataRules"]),
        .library(name: "StrataReporters", targets: ["StrataReporters"]),
        // `swift package strata check`, and Strata in Xcode's project context menu.
        .plugin(name: "StrataPlugin", targets: ["StrataPlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        // YAML parsing for strata.yml (decision D1). Its node API keeps line numbers for error messages.
        .package(url: "https://github.com/jpsim/Yams", from: "5.1.0"),
        // Reading .xcodeproj / .xcworkspace files (decision D2).
        .package(url: "https://github.com/tuist/XcodeProj", from: "9.17.0"),
    ],
    targets: [
        // Graph model and algorithms. No dependencies, so other tools can embed it.
        .target(name: "StrataCore"),

        // Extractors: build a ModuleGraph from a project on disk.
        .target(name: "StrataSPM", dependencies: ["StrataCore"]),
        .target(
            name: "StrataXcode",
            dependencies: [
                "StrataCore",
                // Xcode projects only exist on macOS, so Linux builds skip XcodeProj entirely.
                .product(name: "XcodeProj", package: "XcodeProj", condition: .when(platforms: [.macOS])),
            ]
        ),

        // Scans source files for `import` statements and adds them to the graph.
        .target(name: "StrataImports", dependencies: ["StrataCore"]),

        // A whole repository: SPM packages + Xcode projects + imports, merged into one graph.
        .target(name: "StrataProject", dependencies: ["StrataCore", "StrataSPM", "StrataXcode", "StrataImports"]),

        // Config → violations.
        .target(name: "StrataRules", dependencies: ["StrataCore", "Yams"]),

        // Violations and graphs → text, JSON, SARIF, DOT, HTML, ...
        .target(name: "StrataReporters", dependencies: ["StrataCore", "StrataRules"]),

        // Thin CLI over the libraries.
        .executableTarget(
            name: "StrataCLI",
            dependencies: [
                "StrataCore",
                "StrataProject",
                "StrataRules",
                "StrataReporters",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),

        .plugin(
            name: "StrataPlugin",
            // No write permission on purpose: declaring it makes SwiftPM require
            // --allow-writing-to-package-directory on every run, even a read-only `check`.
            capability: .command(
                intent: .custom(verb: "strata", description: "Check the package's module dependencies against strata.yml.")
            ),
            dependencies: ["StrataCLI"]
        ),

        // Shared helpers for tests (fixture lookup). Not exported as a product.
        .target(name: "StrataTestSupport"),

        .testTarget(name: "StrataCoreTests", dependencies: ["StrataCore", "StrataTestSupport"]),
        .testTarget(name: "StrataSPMTests", dependencies: ["StrataCore", "StrataSPM", "StrataTestSupport"]),
        .testTarget(name: "StrataXcodeTests", dependencies: ["StrataCore", "StrataXcode", "StrataTestSupport"]),
        .testTarget(name: "StrataProjectTests", dependencies: ["StrataCore", "StrataProject", "StrataTestSupport"]),
        .testTarget(name: "StrataImportsTests", dependencies: ["StrataCore", "StrataImports", "StrataSPM", "StrataTestSupport"]),
        // Depends on StrataCLI so that `swift test` builds the binary these tests run.
        .testTarget(name: "StrataCLITests", dependencies: ["StrataCLI", "StrataTestSupport"]),
        .testTarget(name: "StrataRulesTests", dependencies: ["StrataCore", "StrataRules", "StrataSPM", "StrataImports", "StrataTestSupport"]),
        .testTarget(
            name: "StrataReportersTests",
            dependencies: ["StrataCore", "StrataRules", "StrataReporters"],
            exclude: ["Snapshots"]  // expected outputs, read from disk by the tests
        ),
    ]
)
