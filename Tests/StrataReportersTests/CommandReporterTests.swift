import StrataCore
@testable import StrataReporters
import StrataRules
import Testing

@Suite struct ExplainReporterTests {
    @Test func everyPathWithHowEachStepIsKnown() {
        let output = ExplainReporter().render(from: "App", to: "Domain", in: sampleDocument.graph, limit: 10, violations: sampleDocument.violations)
        #expect(output == """
        'App' depends on 'Domain' in 3 ways:

          App → ProfileFeature → Domain
            App → ProfileFeature      declared and imported (Sources/App/App.swift:1)
            ProfileFeature → Domain   imported, not declared (Sources/ProfileFeature/P.swift:2)  ✗ no_implicit_dependencies

          App → SearchFeature → Domain
            App → SearchFeature      declared and imported (Sources/App/App.swift:1)
            SearchFeature → Domain   declared and imported (Sources/SearchFeature/SearchFeature.swift:1)

          App → ProfileFeature → SearchFeature → Domain
            App → ProfileFeature             declared and imported (Sources/App/App.swift:1)
            ProfileFeature → SearchFeature   declared and imported (Sources/ProfileFeature/ProfileFeature.swift:1)  ✗ features-isolated
            SearchFeature → Domain           declared and imported (Sources/SearchFeature/SearchFeature.swift:1)

        """)
    }

    @Test func truncatedAndMissingPaths() {
        let limited = ExplainReporter().render(from: "App", to: "Domain", in: sampleDocument.graph, limit: 1)
        #expect(limited.hasPrefix("'App' depends on 'Domain' in more than 1 ways (showing 1):"))
        #expect(limited.hasSuffix("There are more paths. Use --limit to see more.\n"))
        #expect(ExplainReporter().render(from: "Domain", to: "App", in: sampleDocument.graph, limit: 5) == """
        'Domain' doesn't depend on 'App', directly or indirectly.
        But 'App' depends on 'Domain': try `strata explain App Domain`.

        """)
    }
}

@Suite struct MetricsReporterTests {
    let reporter = MetricsReporter()

    @Test func textTable() {
        let output = reporter.render(reporter.summarize(layeredGraph, sort: .impact), format: .text)
        #expect(output == """
        Module           Fan-in  Fan-out  Instability  Depth  Transitive  Rebuild impact
        ───────────────  ──────  ───────  ───────────  ─────  ──────────  ──────────────
        DesignSystem          2        0         0.00      0           0               3
        Domain                1        0         0.00      0           0               3
        SearchInterface       1        1         0.50      1           1               2
        ProfileFeature        1        1         0.50      1           1               1
        SearchFeature         1        2         0.67      2           3               1
        App                   0        2         1.00      3           5               0

        Longest dependency chain (4 steps): App → SearchFeature → SearchInterface → Domain
        Cycles: none
        Hubs: none

        """)
    }

    @Test func csvAndSorting() {
        let csv = reporter.render(reporter.summarize(layeredGraph, sort: .name), format: .csv).split(separator: "\n")
        #expect(csv[0] == "module,fan_in,fan_out,instability,depth,transitive_dependencies,rebuild_impact")
        #expect(csv[1] == "App,0,2,1.0000,3,5,0")
        #expect(reporter.summarize(layeredGraph, sort: .fanOut).modules.map(\.module).prefix(2) == ["App", "SearchFeature"])
    }

    @Test func hubsAreHighOnBothImpactAndTransitiveDependencies() {
        // Hub: used by A, B and C, and uses X, Y and Z, all directly.
        let hub = graph("A -> Hub", "B -> Hub", "C -> Hub", "Hub -> X", "Hub -> Y", "Hub -> Z")
        #expect(MetricsReporter.hubs(hub.metrics()) == ["Hub"])
        // A utility used everywhere isn't a hub: it uses nothing.
        let utility = graph("A -> Utilities", "B -> Utilities", "C -> Utilities")
        #expect(MetricsReporter.hubs(utility.metrics()) == [])
        #expect(MetricsReporter.percentile90([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]) == 9)
    }
}

/// The helper from StrataCoreTests, repeated: test targets can't share code.
func graph(_ edges: String...) -> ModuleGraph {
    var graph = ModuleGraph()
    for edge in edges {
        let parts = edge.components(separatedBy: " -> ")
        graph.add(Module(name: parts[0], kind: .library, origin: .firstParty))
        graph.add(Module(name: parts[1], kind: .library, origin: .firstParty))
        graph.addDeclaredDependency(from: parts[0], to: parts[1])
    }
    return graph
}

let layeredGraph = graph(
    "App -> SearchFeature", "App -> ProfileFeature", "SearchFeature -> SearchInterface",
    "SearchFeature -> DesignSystem", "ProfileFeature -> DesignSystem", "SearchInterface -> Domain"
)

@Suite struct DiffReporterTests {
    let diff: GraphDiff = {
        var old = graph("App -> Feature", "Feature -> Legacy")
        old.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "F.swift", line: 1))
        var new = graph("App -> Feature", "Feature -> Analytics")
        new.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "F.swift", line: 1))
        new.addDeclaredDependency(from: "Feature", to: "Networking")
        return GraphDiff(from: old, to: new)
    }()

    @Test func markdownForPullRequests() {
        #expect(DiffReporter().render(diff, old: "main (304fc38)", new: "the working tree", format: .markdown) == """
        ### Module graph changes

        From main (304fc38) to the working tree: **1 dependency added, 1 dependency removed, 1 dependency changed, 1 module added, 1 module removed.**

        | | Dependency | |
        |---|---|---|
        | ➕ | `Feature` → `Analytics` | declared, not imported |
        | ➖ | `Feature` → `Legacy` | was declared, not imported |
        | ✏️ | `Feature` → `Networking` | was imported, not declared, now declared and imported |

        **Modules added:** `Analytics`

        **Modules removed:** `Legacy`

        """)
    }

    @Test func text() {
        #expect(DiffReporter().render(diff, old: "a", new: "b", format: .text) == """
        Module graph changes from a to b:

        1 dependency added, 1 dependency removed, 1 dependency changed, 1 module added, 1 module removed.

          + module Analytics
          - module Legacy

          + Feature → Analytics  (declared, not imported)
          - Feature → Legacy  (was declared, not imported)
          ~ Feature → Networking  (was imported, not declared, now declared and imported)

        """)
        #expect(DiffReporter().render(GraphDiff(from: ModuleGraph(), to: ModuleGraph()), old: "a", new: "b", format: .text)
            == "Module graph changes from a to b:\n\nNo changes to the module graph.\n")
    }
}
