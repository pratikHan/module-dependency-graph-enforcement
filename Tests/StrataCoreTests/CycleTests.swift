import StrataCore
import Testing

@Suite struct CycleTests {
    @Test func acyclicGraphHasOnlySingletonComponents() {
        #expect(layeredGraph.stronglyConnectedComponents().allSatisfy { $0.count == 1 })
        #expect(layeredGraph.stronglyConnectedComponents().count == 6)
        #expect(layeredGraph.cycles().isEmpty)
    }

    @Test func findsTwoSeparateCycles() {
        // Same shape as the spm-import-cycle fixture.
        let graph = graph(
            "OrdersFeature -> PaymentsFeature",
            "PaymentsFeature -> OrdersFeature",
            "OrdersFeature -> Core",
            "PaymentsFeature -> Core",
            "Core -> Utilities",
            "Utilities -> Core"
        )
        #expect(graph.cycles() == [
            Cycle(modules: ["Core", "Utilities"], path: ["Core", "Utilities", "Core"]),
            Cycle(modules: ["OrdersFeature", "PaymentsFeature"], path: ["OrdersFeature", "PaymentsFeature", "OrdersFeature"]),
        ])
    }

    @Test func overlappingCyclesShareOneComponentAndReportTheShortestPath() {
        // A → B → C → A and A → D → A overlap at A.
        let graph = graph("A -> B", "B -> C", "C -> A", "A -> D", "D -> A", "C -> E")
        let cycles = graph.cycles()
        #expect(cycles.count == 1)
        #expect(cycles[0].modules == ["A", "B", "C", "D"])
        #expect(cycles[0].path == ["A", "D", "A"])
    }

    @Test func longCycleReturnsFullPath() {
        let graph = graph("A -> B", "B -> C", "C -> D", "D -> A")
        #expect(graph.cycles().first?.path == ["A", "B", "C", "D", "A"])
    }

    @Test func deepGraphDoesNotOverflowTheStack() {
        var graph = ModuleGraph()
        let count = 20_000
        for i in 0..<count {
            graph.addDeclaredDependency(from: "M\(i)", to: "M\(i + 1)")
        }
        graph.addDeclaredDependency(from: "M\(count)", to: "M0")
        #expect(graph.cycles().first?.modules.count == count + 1)
    }
}
