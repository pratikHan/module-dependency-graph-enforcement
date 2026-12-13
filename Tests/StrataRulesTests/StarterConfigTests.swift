import StrataCore
@testable import StrataRules
import Testing

@Suite struct StarterConfigTests {
    func graph(_ modules: [(String, Module.Kind)]) -> ModuleGraph {
        var graph = ModuleGraph()
        for (name, kind) in modules {
            graph.add(Module(name: name, kind: kind, origin: .firstParty))
        }
        graph.add(Module(name: "Alamofire", kind: .library, origin: .externalPackage))
        return graph
    }

    @Test func recognizesConventionsAndStacksThemInOrder() throws {
        let graph = graph([
            ("ShopApp", .executable), ("SearchFeature", .library), ("CartFeature", .library),
            ("SearchAPI", .library), ("Networking", .library), ("Domain", .library),
            ("DesignSystem", .library), ("Utilities", .library), ("Analytics", .library),
            ("SearchFeatureTests", .test),
        ])
        let text = StarterConfig.generate(for: graph)
        #expect(text.contains("""
        groups:
          app: ["*App"]
          features: ["*Feature"]
          interfaces: ["*API"]
          data: ["*Networking"]
          domain: ["*Domain"]
          ui: ["*DesignSystem"]
          core: ["*Utilities"]

        # Top layer first. Each layer may only depend on the layers below it.
        layers: [app, features, interfaces, data, domain, ui, core]
        """))
        #expect(text.contains("  - id: features-isolated"))
        #expect(text.hasSuffix("# Not in any group yet: Analytics\n"))

        // The generated file must be a valid config for the same project.
        let config = try #require(ConfigParser.parse(text).config)
        let (resolved, diagnostics) = ResolvedConfig.resolve(config, against: graph)
        #expect(diagnostics == [])
        #expect(resolved.modules(in: "features") == ["CartFeature", "SearchFeature"])
    }

    @Test func executablesJoinTheAppGroupWhateverTheirName() throws {
        let graph = graph([("shopctl", .executable), ("SearchFeature", .library), ("UserData", .library)])
        let text = StarterConfig.generate(for: graph)
        #expect(text.contains("  app: [\"shopctl\"]"))
        let (resolved, diagnostics) = ResolvedConfig.resolve(try #require(ConfigParser.parse(text).config), against: graph)
        #expect(diagnostics == [])
        #expect(resolved.modules(in: "app") == ["shopctl"])
        #expect(resolved.modules(in: "data") == ["UserData"])
    }

    @Test func modulesMatchingTwoConventionsStayInTheHigherGroup() throws {
        // The executable DemoClient joins app; data's *Client pattern also matches it,
        // so data must leave it out, or DemoClient would be in two layers.
        let graph = graph([("DemoClient", .executable), ("APIClient", .library)])
        let text = StarterConfig.generate(for: graph)
        #expect(text.contains("""
          data:
            modules: ["*Client"]
            except: ["DemoClient"]
        """))
        let (resolved, diagnostics) = ResolvedConfig.resolve(try #require(ConfigParser.parse(text).config), against: graph)
        #expect(diagnostics == [])
        #expect(resolved.modules(in: "app") == ["DemoClient"])
        #expect(resolved.modules(in: "data") == ["APIClient"])
    }

    @Test func unrecognizedProjectsGetAnExample() throws {
        let text = StarterConfig.generate(for: graph([("Alpha", .library), ("Beta", .library)]))
        #expect(text.contains("# No naming conventions recognized."))
        #expect(!text.contains("layers:"))
        #expect(ConfigParser.parse(text).config != nil)
    }
}
