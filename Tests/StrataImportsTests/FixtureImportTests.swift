import Foundation
import StrataCore
import StrataImports
import StrataSPM
import StrataTestSupport
import Testing

/// The full pipeline on the fixtures: SPM extraction, then import scanning.
@Suite struct FixtureImportTests {
    func extract(_ fixture: String) async throws -> ExtractionResult {
        let root = Fixtures.url(fixture)
        var result = try await SPMExtractor().extract(root: root)
        ImportScanner().addImports(to: &result, root: root)
        return result
    }

    func describe(_ dependency: Dependency) -> String {
        var flags: [String] = []
        if dependency.isImplicit { flags.append("implicit") }
        if dependency.isUnused { flags.append("unused") }
        if dependency.isReexported { flags.append("reexported") }
        return "\(dependency.from) -> \(dependency.to)" + (flags.isEmpty ? "" : " [\(flags.joined(separator: ", "))]")
    }

    @Test func edgeCasesFileFindsExactlyTheRealImports() throws {
        let url = Fixtures.url("spm-implicit-imports/Sources/CheckoutFeature/ImportEdgeCases.swift")
        let imports = ImportScanner.swiftImports(in: try String(contentsOf: url, encoding: .utf8))
        #expect(imports == [
            ImportStatement(module: "Foundation", line: 5),
            ImportStatement(module: "Reexports", line: 6, attributes: ["_implementationOnly"]),
            ImportStatement(module: "CheckoutInterface", line: 7, kind: "struct"),
            ImportStatement(module: "UIKit", line: 10, isConditional: true),
        ])
    }

    @Test func implicitAndUnusedDependencies() async throws {
        let result = try await extract("spm-implicit-imports")
        #expect(result.diagnostics.isEmpty)
        #expect(result.graph.dependencies.map(describe) == [
            "CheckoutFeature -> Analytics [unused]",
            "CheckoutFeature -> CheckoutInterface",
            "CheckoutFeature -> Foundation [implicit]",
            "CheckoutFeature -> Networking [implicit]",
            "CheckoutFeature -> Persistence [implicit]",
            "CheckoutFeature -> Reexports",
            "CheckoutFeature -> UIKit [implicit]",
            "CheckoutFeatureTests -> CheckoutFeature",
            "CheckoutFeatureTests -> XCTest [implicit]",
            "CheckoutInterface -> Networking",
            "Networking -> Persistence",
            "Reexports -> Persistence [reexported]",
        ])
        #expect(result.graph.dependency(from: "CheckoutFeature", to: "Networking")?.importLocations
            == [SourceLocation(file: "Sources/CheckoutFeature/Checkout.swift", line: 2)])
        #expect(result.graph["UIKit"]?.origin == .system)
        #expect(result.graph["Foundation"]?.origin == .system)
    }

    @Test func importCyclesAppearOnceImportsAreScanned() async throws {
        let result = try await extract("spm-import-cycle")
        #expect(result.graph.cycles() == [
            Cycle(modules: ["Core", "Utilities"], path: ["Core", "Utilities", "Core"]),
            Cycle(modules: ["OrdersFeature", "PaymentsFeature"], path: ["OrdersFeature", "PaymentsFeature", "OrdersFeature"]),
        ])
    }

    @Test func cleanFixturesHaveNoFirstPartyImplicitOrUnusedDependencies() async throws {
        for fixture in ["spm-layered", "spm-multi-package"] {
            let result = try await extract(fixture)
            let firstParty = result.graph.subgraph(modules: { $0.origin != .system })
            #expect(firstParty.dependencies.filter { $0.isImplicit || $0.isUnused }.map(describe) == [], "\(fixture)")
            #expect(result.diagnostics.isEmpty, "\(fixture)")
        }
    }
}
