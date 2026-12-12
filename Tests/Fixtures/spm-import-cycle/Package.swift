// swift-tools-version: 5.9
// SPM rejects cycles between declared target dependencies, so real-world cycles
// show up through undeclared imports instead:
//   OrdersFeature → PaymentsFeature (declared)
//   PaymentsFeature → OrdersFeature (import only)       => 2-cycle
//   Core → Utilities (declared), Utilities → Core (import only) => 2-cycle
// This package does not build; Strata must still read it without building.
import PackageDescription

let package = Package(
    name: "ImportCycle",
    platforms: [.iOS(.v16), .macOS(.v13)],
    targets: [
        .target(name: "OrdersFeature", dependencies: ["PaymentsFeature", "Core"]),
        .target(name: "PaymentsFeature", dependencies: ["Core"]),
        .target(name: "Core", dependencies: ["Utilities"]),
        .target(name: "Utilities"),
    ]
)
