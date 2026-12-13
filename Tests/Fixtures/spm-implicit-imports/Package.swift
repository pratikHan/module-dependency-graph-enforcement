// swift-tools-version: 5.9
// Builds fine, but only because SPM exposes transitive modules:
//   - CheckoutFeature imports Networking without declaring it (implicit).
//   - CheckoutFeature also imports Persistence without declaring it, but that's fine:
//     its declared dependency Reexports does `@_exported import Persistence`.
//   - CheckoutFeature declares Analytics but never imports it (unused).
//   - Edge cases for the import scanner live in CheckoutFeature/ImportEdgeCases.swift.
import PackageDescription

let package = Package(
    name: "ImplicitImports",
    platforms: [.iOS(.v16), .macOS(.v13)],
    targets: [
        .target(name: "CheckoutFeature", dependencies: ["CheckoutInterface", "Analytics", "Reexports"]),
        .target(name: "CheckoutInterface", dependencies: ["Networking"]),
        .target(name: "Networking", dependencies: ["Persistence"]),
        .target(name: "Persistence"),
        .target(name: "Analytics"),
        // Re-exports Persistence via @_exported, so importing Reexports makes Persistence visible.
        .target(name: "Reexports", dependencies: ["Persistence"]),
        .testTarget(name: "CheckoutFeatureTests", dependencies: ["CheckoutFeature"]),
    ]
)
