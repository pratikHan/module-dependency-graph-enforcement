// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Strata",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "strata", targets: ["StrataCLI"]),
        .library(name: "StrataCore", targets: ["StrataCore"]),
        .library(name: "StrataSPM", targets: ["StrataSPM"]),
        .library(name: "StrataImports", targets: ["StrataImports"]),
        .library(name: "StrataXcode", targets: ["StrataXcode"]),
        .library(name: "StrataRules", targets: ["StrataRules"]),
        .library(name: "StrataReporters", targets: ["StrataReporters"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        // YAML parsing for strata.yml (decision D1). Its node API keeps line numbers for error messages.
        .package(url: "https://github.com/jpsim/Yams", from: "5.1.0"),
    ],
    targets: [
        // Graph model and algorithms. No dependencies, so other tools can embed it.
        .target(name: "StrataCore"),

        // Extractors: build a ModuleGraph from a project on disk.
        .target(name: "StrataSPM", dependencies: ["StrataCore"]),
        .target(name: "StrataXcode", dependencies: ["StrataCore"]),

        // Scans source files for `import` statements and adds them to the graph.
        .target(name: "StrataImports", dependencies: ["StrataCore"]),

        // Config → violations.
        .target(name: "StrataRules", dependencies: ["StrataCore", "Yams"]),

        // Violations and graphs → text, JSON, SARIF, DOT, HTML, ...
        .target(name: "StrataReporters", dependencies: ["StrataCore", "StrataRules"]),

        // Thin CLI over the libraries.
        .executableTarget(
            name: "StrataCLI",
            dependencies: [
                "StrataCore",
                "StrataSPM",
                "StrataXcode",
                "StrataImports",
                "StrataRules",
                "StrataReporters",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),

        // Shared helpers for tests (fixture lookup). Not exported as a product.
        .target(name: "StrataTestSupport"),

        .testTarget(name: "StrataCoreTests", dependencies: ["StrataCore", "StrataTestSupport"]),
        .testTarget(name: "StrataSPMTests", dependencies: ["StrataSPM", "StrataTestSupport"]),
        .testTarget(name: "StrataXcodeTests", dependencies: ["StrataXcode", "StrataTestSupport"]),
        .testTarget(name: "StrataImportsTests", dependencies: ["StrataImports", "StrataSPM", "StrataTestSupport"]),
        .testTarget(name: "StrataCLITests", dependencies: ["StrataCLI", "StrataTestSupport"]),
        .testTarget(name: "StrataRulesTests", dependencies: ["StrataRules", "StrataSPM", "StrataImports", "StrataTestSupport"]),
        .testTarget(name: "StrataReportersTests", dependencies: ["StrataReporters", "StrataTestSupport"]),
    ]
)
