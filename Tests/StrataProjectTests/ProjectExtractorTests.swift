import Foundation
import StrataCore
@testable import StrataProject
import StrataTestSupport
import Testing

@Suite struct MergeTests {
    let packages: ExtractionResult = {
        var result = ExtractionResult()
        for name in ["Domain", "Networking", "Analytics"] {
            result.graph.add(Module(name: name, kind: .library, origin: .firstParty))
        }
        result.products = [
            PackageProduct(package: "Packages/Core", packageName: "Core", name: "CoreKit", modules: ["Domain", "Networking"]),
            PackageProduct(package: "Packages/Other", packageName: "Other", name: "CoreKit", modules: ["Analytics"]),
        ]
        return result
    }()

    func projects(_ dependencies: [ProductDependency]) -> ExtractionResult {
        var result = ExtractionResult()
        result.graph.add(Module(name: "App", kind: .executable, origin: .firstParty))
        result.productDependencies = dependencies
        return result
    }

    @Test func productsResolveToTheirModulesPreferringTheReferencedPackage() {
        let merged = ProjectExtractor.merge(packages, projects([ProductDependency(from: "App", product: "CoreKit", packages: ["Packages/Other"])]))
        #expect(merged.graph.dependencies(of: "App").map(\.to) == ["Analytics"])
        #expect(merged.graph.dependency(from: "App", to: "Analytics")?.products == ["Other/CoreKit"])
    }

    @Test func withoutAKnownPackageAnyLocalProductOfThatNameMatches() {
        let merged = ProjectExtractor.merge(packages, projects([ProductDependency(from: "App", product: "CoreKit", packages: [])]))
        #expect(merged.graph.dependencies(of: "App").map(\.to) == ["Domain", "Networking"])
    }

    @Test func unknownProductsBecomeExternalModules() {
        let merged = ProjectExtractor.merge(packages, projects([ProductDependency(from: "App", product: "OutsideKit", packages: ["../Outside"])]))
        #expect(merged.graph["OutsideKit"]?.origin == .externalPackage)
        #expect(merged.graph.dependencies(of: "App").map(\.to) == ["OutsideKit"])
    }

    @Test func aModuleDefinedTwiceKeepsThePackageVersion() {
        var xcode = projects([])
        xcode.graph.add(Module(name: "Domain", kind: .library, origin: .firstParty, tags: ["project:Generated"]))
        xcode.graph.addDeclaredDependency(from: "Domain", to: "App")
        xcode.manifests["Domain"] = "Generated.xcodeproj/project.pbxproj"
        let merged = ProjectExtractor.merge(packages, xcode)
        #expect(merged.graph["Domain"]?.tags == [])
        #expect(merged.graph.dependencies(of: "Domain").isEmpty)
        #expect(merged.diagnostics == [Diagnostic(
            .warning, "Module 'Domain' is defined by a Swift package and by an Xcode target; using the package.",
            file: "Generated.xcodeproj/project.pbxproj"
        )])
    }
}

@Suite struct ProjectFixtureTests {
    #if os(macOS)  // Xcode projects are only read on macOS
    func describe(_ dependency: Dependency) -> String {
        var flags: [String] = []
        if dependency.isImplicit { flags.append("implicit") }
        if dependency.isUnused { flags.append("unused") }
        return "\(dependency.from) -> \(dependency.to)" + (flags.isEmpty ? "" : " [\(flags.joined(separator: ", "))]")
    }

    @Test func mixedRepositoryJoinsXcodeAndPackages() async throws {
        let result = try await ProjectExtractor().extract(root: Fixtures.url("mixed-xcode-spm"))
        #expect(result.diagnostics == [])
        let firstParty = result.graph.subgraph(modules: { $0.origin != .system })
        #expect(firstParty.dependencies.map(describe) == [
            "MixedApp -> Domain",       // through the local CoreKit product…
            "MixedApp -> Networking",   // …which contains two modules
            "MixedAppTests -> Domain [implicit]",
            "MixedAppTests -> MixedApp",
            "Networking -> Domain",
        ])
        #expect(result.graph.dependency(from: "MixedApp", to: "Domain")?.products == ["Core/CoreKit"])
        #expect(result.manifests["Domain"] == "Packages/Core/Package.swift")
        #expect(result.manifests["MixedApp"] == "MixedApp.xcodeproj/project.pbxproj")
    }

    @Test func pureXcodeRepositoryDoesNotWarnAboutMissingPackages() async throws {
        let result = try await ProjectExtractor().extract(root: Fixtures.url("xcode-multi-project"))
        #expect(result.diagnostics == [])
    }
    #else
    @Test func xcodeProjectsAreSkippedWithOneExplanationOffMacOS() async throws {
        let result = try await ProjectExtractor().extract(root: Fixtures.url("xcode-multi-project"))
        #expect(result.diagnostics.map(\.message) == ["Xcode projects can only be read on macOS; skipping 3."])
    }
    #endif

    @Test func emptyDirectoryWarnsOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("strata-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try await ProjectExtractor().extract(root: root)
        #expect(result.diagnostics.map(\.message) == ["No Swift package or Xcode project found under \(root.canonical.path)."])
    }
}
