#if os(macOS)
import Foundation
import StrataCore
import StrataTestSupport
import StrataXcode
import Testing

/// The real Xcode fixtures. Every one of them builds with `xcodebuild` (see
/// Tests/Fixtures/README.md), so these are projects Xcode itself accepts.
@Suite struct XcodeFixtureTests {
    func extract(_ fixture: String) -> ExtractionResult {
        XcodeExtractor().extract(root: Fixtures.url(fixture))
    }

    func edges(_ graph: ModuleGraph) -> [String] {
        graph.dependencies.map { "\($0.from) -> \($0.to)" }
    }

    @Test func pureXcodeApp() {
        let result = extract("xcode-app")
        #expect(result.diagnostics == [])
        #expect(edges(result.graph) == [
            "Networking -> Alamofire",          // Swift package product (remote)
            "ProfileFeature -> SearchFeature",  // target dependency + linked framework
            "SearchFeature -> Networking",
            "ShopApp -> ProfileFeature",
            "ShopApp -> SearchFeature",
            "ShopApp -> ShopWidget",            // embedded app extension
            "ShopApp -> UIKit",                 // linked SDK framework
            "ShopAppTests -> ShopApp",
        ])
        #expect(result.graph.dependencies.allSatisfy { $0.isDeclared })

        let modules = Dictionary(uniqueKeysWithValues: result.graph.modules.map { ($0.name, $0) })
        #expect(modules["ShopApp"] == Module(name: "ShopApp", kind: .executable, origin: .firstParty, path: "ShopApp", tags: ["project:ShopApp"]))
        #expect(modules["ShopWidget"]?.kind == .executable)
        #expect(modules["ShopAppTests"]?.kind == .test)
        #expect(modules["Networking"]?.kind == .library)
        #expect(modules["UIKit"]?.origin == .system)
        #expect(modules["Alamofire"] == Module(name: "Alamofire", kind: .library, origin: .externalPackage, tags: ["package:alamofire"]))
        #expect(result.manifests["ProfileFeature"] == "ShopApp.xcodeproj/project.pbxproj")
    }

    @Test func sourcesFromBuildPhasesAndSynchronizedFolders() {
        let result = extract("xcode-app")
        #expect(result.sources == [
            SourceLayout(module: "Networking", directory: "", sourcePaths: ["Networking/APIClient.swift"]),
            // Xcode 16 synchronized folder: everything in it, minus the membership exception.
            SourceLayout(module: "ProfileFeature", directory: "ProfileFeature", excludedPaths: ["Legacy.swift"]),
            SourceLayout(module: "SearchFeature", directory: "", sourcePaths: ["SearchFeature/SearchView.swift"]),
            SourceLayout(module: "ShopApp", directory: "", sourcePaths: ["ShopApp/ContentView.swift", "ShopApp/ShopApp.swift"]),
            SourceLayout(module: "ShopAppTests", directory: "", sourcePaths: ["ShopAppTests/ShopAppTests.swift"]),
            SourceLayout(module: "ShopWidget", directory: "", sourcePaths: ["ShopWidget/ShopWidget.swift"]),
        ])
    }

    @Test func theXcode27FormatReadsTheSameAsTheLegacyOne() {
        let legacy = extract("xcode-app")
        let json = extract("xcode-app-xcproj")
        #expect(json.diagnostics == [])
        #expect(json.graph == legacy.graph)
        #expect(json.sources == legacy.sources)
        #expect(json.manifests["ShopApp"] == "ShopApp.xcodeproj/project.xcproj")
    }

    @Test func localPackageProductsAreLeftForTheProjectExtractor() {
        let result = extract("mixed-xcode-spm")
        #expect(edges(result.graph) == ["MixedAppTests -> MixedApp"])
        #expect(result.productDependencies == [ProductDependency(from: "MixedApp", product: "CoreKit", packages: ["Packages/Core"])])
        #expect(result.sources.map(\.directory) == ["MixedApp", "MixedAppTests"])
    }

    @Test func crossProjectReferences() {
        let result = extract("xcode-multi-project")
        #expect(result.diagnostics == [])
        #expect(edges(result.graph) == ["App -> FeedFeature", "FeedFeature -> Core"])
        #expect(result.graph["FeedFeature"]?.tags == ["project:Features"])
        #expect(result.manifests["Core"] == "Core/Core.xcodeproj/project.pbxproj")
    }

    @Test func discoverySkipsWorkspacesPodsAndBuildOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("strata-xcode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["App.xcodeproj", "Modules/Feature.xcodeproj", "Pods/Pods.xcodeproj", ".build/Gen.xcodeproj",
                     "Shop.xcworkspace/Nested.xcodeproj", "Examples/Demo.xcodeproj"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let found = XcodeExtractor(excludedPaths: ["Examples"]).projectPaths(in: root).map(\.lastPathComponent)
        #expect(found == ["App.xcodeproj", "Feature.xcodeproj"])
    }

    @Test func unreadableProjectIsAnError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("strata-xcode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Broken.xcodeproj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "not a project".write(to: project.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)

        let result = XcodeExtractor().extract(root: root)
        #expect(result.diagnostics.count == 1)
        #expect(result.diagnostics.first?.severity == .error)
        #expect(result.diagnostics.first?.file == "Broken.xcodeproj")
    }
}
#endif
