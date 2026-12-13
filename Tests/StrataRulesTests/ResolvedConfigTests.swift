import StrataCore
@testable import StrataRules
import Testing

@Suite struct ResolvedConfigTests {
    /// SearchFeature, ProfileFeature, FeatureFlags, SearchFeatureTests, Networking (path
    /// Packages/Data/…, tag package:Data), plus external Alamofire and system UIKit.
    let graph: ModuleGraph = {
        var graph = ModuleGraph()
        graph.add(Module(name: "SearchFeature", kind: .library, origin: .firstParty, path: "Packages/Features/Sources/SearchFeature"))
        graph.add(Module(name: "ProfileFeature", kind: .library, origin: .firstParty, path: "Packages/Features/Sources/ProfileFeature"))
        graph.add(Module(name: "FeatureFlags", kind: .library, origin: .firstParty))
        graph.add(Module(name: "SearchFeatureTests", kind: .test, origin: .firstParty))
        graph.add(Module(name: "Networking", kind: .library, origin: .firstParty, path: "Packages/Data/Sources/Networking", tags: ["package:Data"]))
        graph.add(Module(name: "AlamofireFeature", kind: .library, origin: .externalPackage))
        graph.add(Module(name: "UIKit", kind: .library, origin: .system))
        return graph
    }()

    func resolve(_ yaml: String) throws -> (ResolvedConfig, [String]) {
        let config = try #require(ConfigParser.parse(yaml).config)
        let (resolved, diagnostics) = ResolvedConfig.resolve(config, against: graph)
        return (resolved, diagnostics.map { "\($0.line.map(String.init) ?? "-"): \($0.severity.rawValue): \($0.message)" })
    }

    @Test func membershipRules() throws {
        let (resolved, messages) = try resolve("""
        groups:
          features: { modules: ["*Feature*"], kinds: [library], except: [FeatureFlags] }
          everything_with_feature: "*Feature*"
          data_by_path: { paths: ["Packages/Data/**"] }
          data_by_tag: { tags: ["package:Data"] }
          tests: { kinds: [test] }
          mixed: { modules: [FeatureFlags], tags: ["package:Data"] }
        """)
        #expect(messages == [])
        #expect(resolved.modules(in: "features") == ["ProfileFeature", "SearchFeature"])
        // First-party only: the external AlamofireFeature never joins a group.
        #expect(resolved.modules(in: "everything_with_feature") == ["FeatureFlags", "ProfileFeature", "SearchFeature", "SearchFeatureTests"])
        #expect(resolved.modules(in: "data_by_path") == ["Networking"])
        #expect(resolved.modules(in: "data_by_tag") == ["Networking"])
        #expect(resolved.modules(in: "tests") == ["SearchFeatureTests"])
        #expect(resolved.modules(in: "mixed") == ["FeatureFlags", "Networking"])
        #expect(resolved.groups(of: "SearchFeature") == ["features", "everything_with_feature"])
        #expect(resolved.groups(of: "UIKit") == [])
    }

    @Test func patternsThatMatchNothingAreWarnings() throws {
        let (_, messages) = try resolve("""
        groups:
          ghosts: "*Ghost"
          features: ["*Feature", "Serach*"]
          data: { paths: ["Packages/Dta/**"], tags: ["package:Data"] }
          kit: { tags: ["package:Kit"] }
        """)
        #expect(messages == [
            "2: warning: Group 'ghosts' matches no modules.",
            "3: warning: Pattern 'Serach*' in group 'features' matches no module.",
            "4: warning: Path pattern 'Packages/Dta/**' in group 'data' matches no module.",
            "5: warning: Group 'kit' matches no modules.",
        ])
    }

    @Test func layers() throws {
        let (resolved, messages) = try resolve("""
        groups:
          features: "*Feature"
          data: Networking
        layers: [features, data]
        """)
        #expect(messages == [])
        #expect(resolved.layer(of: "SearchFeature") == 0)
        #expect(resolved.layer(of: "Networking") == 1)
        #expect(resolved.layer(of: "FeatureFlags") == nil)
    }

    @Test func moduleInTwoLayersIsAnError() throws {
        let (_, messages) = try resolve("""
        groups:
          features: "*Feature"
          search: "Search*"
        layers: [features, search]
        """)
        #expect(messages == ["4: error: Module 'SearchFeature' is in layers 'features' and 'search'. A module can only be in one layer."])
    }

    @Test func staleExceptionsAreWarnings() throws {
        let (_, messages) = try resolve("""
        exceptions:
          - { from: SearchFeature, to: UIKit, reason: Matches external and system modules too. }
          - { from: OldFeature, to: Networking, reason: Module was deleted. }
        """)
        #expect(messages == ["3: warning: The exception OldFeature → Networking no longer applies: 'from' matches no module."])
    }
}
