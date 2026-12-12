/// The graph with every strongly connected component collapsed into one node.
///
/// Collapsing cycles always leaves a DAG, so "depth" and "longest chain" are well defined
/// even when the module graph has cycles.
struct Condensation {
    /// Components in Tarjan order: each one comes after every component it depends on.
    let components: [[Int]]
    /// `componentOf[module]` is the index of the module's component.
    let componentOf: [Int]
    /// Component-level edges, sorted, without self-edges.
    let successors: [[Int]]

    init(_ graph: IndexedGraph) {
        let components = graph.stronglyConnectedComponents()
        var componentOf = Array(repeating: 0, count: graph.count)
        for (component, members) in components.enumerated() {
            for member in members {
                componentOf[member] = component
            }
        }
        self.components = components
        self.componentOf = componentOf
        self.successors = components.indices.map { component in
            let targets = components[component].flatMap { graph.successors[$0] }.map { componentOf[$0] }
            return Set(targets).subtracting([component]).sorted()
        }
    }

    /// For each component, the number of edges on the longest chain below it. Sinks are 0.
    func depths() -> [Int] {
        var depth = Array(repeating: 0, count: components.count)
        // Tarjan order guarantees successors are computed before the components that use them.
        for component in components.indices {
            for next in successors[component] {
                assert(next < component, "components must be in reverse topological order")
                depth[component] = max(depth[component], depth[next] + 1)
            }
        }
        return depth
    }
}

extension ModuleGraph {
    /// The longest dependency chain: the critical path that limits parallel builds (FR-17).
    ///
    /// Cycles are collapsed first, so each step is a group of modules: usually a single
    /// module, or several when they form a cycle. Ties go to the alphabetically first module.
    public func longestChain() -> [[String]] {
        let graph = IndexedGraph(self)
        guard graph.count > 0 else { return [] }
        let condensation = Condensation(graph)
        let depth = condensation.depths()
        let first = { (component: Int) in condensation.components[component][0] }

        var current = condensation.components.indices.min { a, b in
            depth[a] != depth[b] ? depth[a] > depth[b] : first(a) < first(b)
        }!
        var chain = [current]
        while let next = condensation.successors[current]
            .filter({ depth[$0] == depth[current] - 1 })
            .min(by: { first($0) < first($1) })
        {
            chain.append(next)
            current = next
        }
        return chain.map { condensation.components[$0].map { graph.names[$0] } }
    }
}
