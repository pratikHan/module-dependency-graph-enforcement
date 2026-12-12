import StrataCore
import Testing

@Suite struct MetricsTests {
    @Test func layeredGraphMetrics() {
        // Worked through by hand in learning/01-module-graph.md.
        let metrics = Dictionary(uniqueKeysWithValues: layeredGraph.metrics().map { ($0.module, $0) })

        let expected: [(String, fanIn: Int, fanOut: Int, instability: Double?, depth: Int, transitive: Int, impact: Int)] = [
            ("App", 0, 2, 1.0, 3, 5, 0),
            ("SearchFeature", 1, 2, 2.0 / 3.0, 2, 3, 1),
            ("ProfileFeature", 1, 1, 0.5, 1, 1, 1),
            ("SearchInterface", 1, 1, 0.5, 1, 1, 2),
            ("DesignSystem", 2, 0, 0.0, 0, 0, 3),
            ("Domain", 1, 0, 0.0, 0, 0, 3),
        ]
        for row in expected {
            let m = try! #require(metrics[row.0])
            #expect(m.fanIn == row.fanIn, "\(row.0) fanIn")
            #expect(m.fanOut == row.fanOut, "\(row.0) fanOut")
            #expect(m.instability == row.instability, "\(row.0) instability")
            #expect(m.depth == row.depth, "\(row.0) depth")
            #expect(m.transitiveDependencyCount == row.transitive, "\(row.0) transitive")
            #expect(m.rebuildImpact == row.impact, "\(row.0) rebuild impact")
        }
    }

    @Test func metricsAreSortedByModuleName() {
        #expect(layeredGraph.metrics().map(\.module) == layeredGraph.moduleNames)
    }

    @Test func isolatedModuleHasNoInstability() {
        var graph = ModuleGraph()
        graph.add(Module(name: "Lonely"))
        #expect(graph.metrics().first?.instability == nil)
    }

    @Test func modulesInACycleShareDepthAndDontCountThemselves() {
        // App → A ⇄ B → Leaf
        let graph = graph("App -> A", "A -> B", "B -> A", "B -> Leaf")
        let metrics = Dictionary(uniqueKeysWithValues: graph.metrics().map { ($0.module, $0) })
        #expect(metrics["A"]?.depth == 1)
        #expect(metrics["B"]?.depth == 1)
        #expect(metrics["App"]?.depth == 2)
        #expect(metrics["A"]?.transitiveDependencyCount == 2)  // B, Leaf
        #expect(metrics["Leaf"]?.rebuildImpact == 3)  // A, B, App
    }

    @Test func longestChain() {
        #expect(layeredGraph.longestChain() == [["App"], ["SearchFeature"], ["SearchInterface"], ["Domain"]])
        #expect(graph("App -> A", "A -> B", "B -> A", "B -> Leaf").longestChain() == [["App"], ["A", "B"], ["Leaf"]])
        #expect(ModuleGraph().longestChain().isEmpty)
    }
}
