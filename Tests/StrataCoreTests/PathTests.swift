import StrataCore
import Testing

@Suite struct PathTests {
    @Test func findsEveryPathShortestFirst() {
        let graph = graph("A -> B", "B -> D", "A -> C", "C -> D", "A -> D", "C -> E")
        let result = graph.paths(from: "A", to: "D")
        #expect(result.paths == [["A", "D"], ["A", "B", "D"], ["A", "C", "D"]])
        #expect(!result.isTruncated)
    }

    @Test func explainsWhySearchFeaturePullsInDomain() {
        #expect(layeredGraph.paths(from: "App", to: "Domain").paths == [["App", "SearchFeature", "SearchInterface", "Domain"]])
    }

    @Test func noPathWhenUnreachableOrSameModule() {
        #expect(layeredGraph.paths(from: "Domain", to: "App").paths.isEmpty)
        #expect(layeredGraph.paths(from: "App", to: "App").paths.isEmpty)
        #expect(layeredGraph.paths(from: "App", to: "Missing").paths.isEmpty)
    }

    @Test func stopsAtLimitAndReportsTruncation() {
        // A chain of 10 diamonds has 2^10 = 1024 paths.
        var graph = ModuleGraph()
        for i in 0..<10 {
            graph.addDeclaredDependency(from: "N\(i)", to: "L\(i)")
            graph.addDeclaredDependency(from: "N\(i)", to: "R\(i)")
            graph.addDeclaredDependency(from: "L\(i)", to: "N\(i + 1)")
            graph.addDeclaredDependency(from: "R\(i)", to: "N\(i + 1)")
        }
        #expect(graph.paths(from: "N0", to: "N10", limit: 2000).paths.count == 1024)
        #expect(graph.paths(from: "N0", to: "N10", limit: 2000).isTruncated == false)

        let limited = graph.paths(from: "N0", to: "N10", limit: 5)
        #expect(limited.paths.count == 5)
        #expect(limited.isTruncated)

        #expect(graph.paths(from: "N0", to: "N10", limit: 1024).isTruncated == false)
    }

    @Test func pathsThroughCyclesStaySimple() {
        let graph = graph("A -> B", "B -> A", "B -> C")
        #expect(graph.paths(from: "A", to: "C").paths == [["A", "B", "C"]])
    }

    @Test func shortestPath() {
        let graph = graph("A -> B", "B -> C", "C -> D", "A -> C")
        #expect(graph.shortestPath(from: "A", to: "D") == ["A", "C", "D"])
        #expect(graph.shortestPath(from: "D", to: "A") == nil)
        #expect(graph.shortestPath(from: "A", to: "A") == nil)
    }

    @Test func transitiveDependenciesAndDependents() {
        #expect(layeredGraph.transitiveDependencies(of: "SearchFeature") == ["DesignSystem", "Domain", "SearchInterface"])
        #expect(layeredGraph.transitiveDependents(of: "DesignSystem") == ["App", "ProfileFeature", "SearchFeature"])
        #expect(layeredGraph.transitiveDependencies(of: "Missing").isEmpty)
    }
}
