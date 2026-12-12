import Foundation
import StrataCore
import StrataSPM
import StrataTestSupport
import Testing

/// Runs the real `swift package dump-package` against the fixture repositories.
@Suite struct FixtureExtractionTests {
    func extract(_ fixture: String) async throws -> ExtractionResult {
        try await SPMExtractor().extract(root: Fixtures.url(fixture))
    }

    func edges(_ graph: ModuleGraph) -> [String] {
        graph.dependencies.map { "\($0.from) -> \($0.to)" }
    }

    @Test func layeredFixture() async throws {
        let result = try await extract("spm-layered")
        #expect(result.diagnostics.isEmpty)
        #expect(edges(result.graph) == [
            "App -> ProfileFeature",
            "App -> SearchFeature",
            "Networking -> Domain",
            "ProfileFeature -> DesignSystem",
            "ProfileFeature -> ProfileInterface",
            "ProfileInterface -> Domain",
            "SearchFeature -> DesignSystem",
            "SearchFeature -> ProfileInterface",
            "SearchFeature -> SearchInterface",
            "SearchFeatureTests -> SearchFeature",
            "SearchInterface -> Domain",
        ])
        #expect(result.graph["SearchFeatureTests"]?.kind == .test)
        #expect(result.sources.first { $0.module == "SearchFeatureTests" }?.directory == "Tests/SearchFeatureTests")
    }

    @Test func multiPackageFixture() async throws {
        let result = try await extract("spm-multi-package")
        #expect(result.diagnostics.isEmpty)
        #expect(edges(result.graph) == [
            "App -> Alamofire",
            "App -> AppSupport",
            "App -> Networking",
            "App -> ProfileFeature",
            "App -> SearchFeature",
            "Networking -> Domain",
            "NetworkingTests -> Networking",
            "ProfileFeature -> Domain",  // via the CoreKit product
            "ProfileFeature -> Networking",  // via the CoreKit product
            "SearchFeature -> Domain",
        ])
        #expect(result.graph["App"]?.kind == .executable)
        #expect(result.graph["App"]?.path == "App/AppSources/Main")
        #expect(result.graph["Alamofire"]?.origin == .externalPackage)
        #expect(result.graph["Domain"]?.tags == ["package:Core"])
        #expect(result.graph.subgraph(modules: \.isFirstParty).moduleNames.contains("Alamofire") == false)
    }

    @Test func importCycleFixtureLoadsEvenThoughItDoesNotBuild() async throws {
        let result = try await extract("spm-import-cycle")
        #expect(result.diagnostics.isEmpty)
        // Declared edges have no cycle; the cycles only appear once imports are scanned (step 3).
        #expect(result.graph.cycles().isEmpty)
        #expect(result.graph.moduleNames == ["Core", "OrdersFeature", "PaymentsFeature", "Utilities"])
    }

    @Test func scanningAllFixturesReportsDuplicateModuleNames() async throws {
        let result = try await SPMExtractor().extract(root: Fixtures.root)
        let duplicates = result.diagnostics.filter { $0.message.contains("is also defined in") }
        // Networking and Domain exist in several fixtures.
        #expect(!duplicates.isEmpty)
        #expect(result.diagnostics.allSatisfy { $0.severity == .warning })
    }

    @Test func extractionDoesNotWriteIntoTheProject() async throws {
        let fixture = Fixtures.url("spm-multi-package")
        let before = try snapshot(of: fixture)
        _ = try await SPMExtractor().extract(root: fixture)
        #expect(try snapshot(of: fixture) == before)
    }

    private func snapshot(of directory: URL) throws -> [String] {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)!
        return enumerator.compactMap { ($0 as? URL)?.path }.sorted()
    }
}
