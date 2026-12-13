import StrataCore
import StrataImports
import StrataRules
import StrataSPM
import StrataTestSupport
import Testing

@Suite struct FixtureConfigTests {
    @Test func layeredFixtureConfigIsValidAndMatchesEveryModule() async throws {
        let root = Fixtures.url("spm-layered")
        let configURL = try #require(ConfigLoader.find(in: root))
        let (config, parseDiagnostics) = ConfigLoader.load(from: configURL)
        #expect(parseDiagnostics == [])

        var extraction = try await SPMExtractor().extract(root: root)
        ImportScanner().addImports(to: &extraction, root: root)
        let (resolved, diagnostics) = ResolvedConfig.resolve(try #require(config), against: extraction.graph)
        #expect(diagnostics == [])

        #expect(resolved.modules(in: "features") == ["ProfileFeature", "SearchFeature"])
        #expect(resolved.modules(in: "interfaces") == ["ProfileInterface", "SearchInterface"])
        let layered = extraction.graph.modules.filter { $0.isFirstParty && resolved.layer(of: $0.name) != nil }.map(\.name)
        #expect(layered == ["App", "DesignSystem", "Domain", "Networking", "ProfileFeature", "ProfileInterface", "SearchFeature", "SearchInterface"])
    }

    @Test func missingConfigFile() {
        #expect(ConfigLoader.find(in: Fixtures.url("spm-import-cycle")) == nil)
    }
}
