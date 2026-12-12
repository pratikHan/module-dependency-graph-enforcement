import Foundation
import StrataCore
@testable import StrataSPM
import Testing

@Suite struct SPMGraphBuilderTests {
    let root = URL(fileURLWithPath: "/repo")

    func package(_ path: String, _ manifest: PackageManifest) -> LoadedPackage {
        LoadedPackage(directory: root.appendingPathComponent(path), manifest: manifest)
    }

    func edges(_ graph: ModuleGraph) -> [String] {
        graph.dependencies.map { "\($0.from) -> \($0.to)" }
    }

    @Test func targetDependenciesWithinOnePackage() {
        let result = SPMGraphBuilder.build(packages: [
            package("", PackageManifest(name: "App", targets: [
                .init(name: "App", dependencies: [.byName("Feature"), .target("Utilities")]),
                .init(name: "Feature", dependencies: [.byName("Utilities")]),
                .init(name: "Utilities"),
            ])),
        ], root: root)

        #expect(edges(result.graph) == ["App -> Feature", "App -> Utilities", "Feature -> Utilities"])
        #expect(result.graph["Feature"] == Module(
            name: "Feature", kind: .library, origin: .firstParty, path: "Sources/Feature", tags: ["package:App"]
        ))
        #expect(result.graph.dependencies.allSatisfy { $0.isDeclared })
        #expect(result.diagnostics.isEmpty)
    }

    @Test func productsOfLocalPackagesResolveToTheirModules() {
        let core = PackageManifest(
            name: "Core",
            products: [.init(name: "CoreKit", targets: ["Domain", "Networking"])],
            targets: [.init(name: "Domain"), .init(name: "Networking")]
        )
        let app = PackageManifest(
            name: "App",
            dependencies: [.init(identity: "core", location: .fileSystem(path: "/repo/Packages/Core/"))],
            targets: [.init(name: "App", dependencies: [.product(name: "CoreKit", package: "Core")])]
        )
        let result = SPMGraphBuilder.build(packages: [package("App", app), package("Packages/Core", core)], root: root)

        #expect(edges(result.graph) == ["App -> Domain", "App -> Networking"])
        #expect(result.graph["Domain"]?.origin == .firstParty)
        #expect(result.graph["Domain"]?.path == "Packages/Core/Sources/Domain")
        #expect(result.graph["CoreKit"] == nil)
    }

    @Test func remoteProductsBecomeExternalModules() {
        let app = PackageManifest(
            name: "App",
            dependencies: [
                .init(identity: "alamofire", location: .remote),
                .init(identity: "swift-collections", location: .remote),
            ],
            targets: [.init(name: "App", dependencies: [
                .byName("Alamofire"),
                .product(name: "OrderedCollections", package: "swift-collections"),
            ])]
        )
        let result = SPMGraphBuilder.build(packages: [package("", app)], root: root)

        #expect(edges(result.graph) == ["App -> Alamofire", "App -> OrderedCollections"])
        #expect(result.graph["Alamofire"] == Module(
            name: "Alamofire", kind: .library, origin: .externalPackage, tags: ["package:alamofire"]
        ))
        #expect(result.graph["OrderedCollections"]?.tags == ["package:swift-collections"])
        #expect(result.sources.map(\.module) == ["App"])
    }

    @Test func localPackagesOutsideTheScannedDirectoryAreExternal() {
        let app = PackageManifest(
            name: "App",
            dependencies: [.init(identity: "shared", location: .fileSystem(path: "/elsewhere/Shared"))],
            targets: [.init(name: "App", dependencies: [.product(name: "SharedKit", package: "Shared")])]
        )
        let result = SPMGraphBuilder.build(packages: [package("", app)], root: root)
        #expect(result.graph["SharedKit"]?.origin == .externalPackage)
    }

    @Test func targetKindsMapToModuleKindsAndOrigins() {
        let result = SPMGraphBuilder.build(packages: [
            package("", PackageManifest(name: "P", targets: [
                .init(name: "Tool", kind: .executable),
                .init(name: "ToolTests", kind: .test),
                .init(name: "Macros", kind: .macro),
                .init(name: "Lint", kind: .plugin),
                .init(name: "Vendor", kind: .binary, path: "Frameworks/Vendor.xcframework"),
                .init(name: "CZlib", kind: .system),
            ])),
        ], root: root)

        let modules = Dictionary(uniqueKeysWithValues: result.graph.modules.map { ($0.name, $0) })
        #expect(modules["Tool"]?.kind == .executable)
        #expect(modules["ToolTests"]?.kind == .test)
        #expect(modules["ToolTests"]?.path == "Tests/ToolTests")
        #expect(modules["Macros"]?.kind == .macro)
        #expect(modules["Lint"]?.kind == .plugin)
        #expect(modules["Lint"]?.path == "Plugins/Lint")
        #expect(modules["Vendor"]?.origin == .externalPackage)
        #expect(modules["CZlib"]?.origin == .system)
        // Only modules with Swift sources to scan get a source layout.
        #expect(result.sources.map(\.module) == ["Macros", "Tool", "ToolTests"])
    }

    @Test func sourceLayoutKeepsExplicitPathsExcludesAndSources() {
        let result = SPMGraphBuilder.build(packages: [
            package("App", PackageManifest(name: "App", targets: [
                .init(name: "Custom", path: "Sources/Custom", exclude: ["dir", "Notes.md"], sources: ["b.swift", "a.swift"]),
            ])),
        ], root: root)
        #expect(result.sources == [SourceLayout(
            module: "Custom", directory: "App/Sources/Custom", excludedPaths: ["Notes.md", "dir"], sourcePaths: ["a.swift", "b.swift"]
        )])
    }

    @Test func duplicateModuleNamesKeepTheFirstPackageAndWarn() {
        let result = SPMGraphBuilder.build(packages: [
            package("B", PackageManifest(name: "B", targets: [.init(name: "Networking", dependencies: [.byName("Extra")]), .init(name: "Extra")])),
            package("A", PackageManifest(name: "A", targets: [.init(name: "Networking")])),
        ], root: root)

        #expect(result.graph["Networking"]?.tags == ["package:A"])
        #expect(result.graph.dependencies(of: "Networking").isEmpty)
        #expect(result.diagnostics == [Diagnostic(
            .warning, "Module 'Networking' is also defined in 'A'; ignoring this one.", file: "B/Package.swift"
        )])
    }
}
