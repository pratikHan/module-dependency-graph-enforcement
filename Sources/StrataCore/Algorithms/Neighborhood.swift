extension ModuleGraph {
    /// The modules within `depth` steps of `module`, following dependencies and dependents,
    /// and the edges between them (FR-22: readable views of large graphs).
    ///
    /// Depth 1 is the module, what it depends on directly, and what depends on it directly.
    public func neighborhood(of module: String, depth: Int) -> ModuleGraph {
        let graph = IndexedGraph(self)
        guard let start = graph.indexOf[module] else { return ModuleGraph() }

        var included: Set<Int> = [start]
        for adjacency in [graph.successors, graph.predecessors] {
            var frontier = [start]
            for _ in 0..<max(0, depth) {
                frontier = frontier.flatMap { adjacency[$0] }.filter { included.insert($0).inserted }
            }
        }
        let names = Set(included.map { graph.names[$0] })
        return subgraph(modules: { names.contains($0.name) })
    }
}
