extension ModuleGraph {
    /// Every module that `module` depends on, directly or indirectly, sorted by name.
    public func transitiveDependencies(of module: String) -> [String] {
        let graph = IndexedGraph(self)
        guard let start = graph.indexOf[module] else { return [] }
        return graph.reachable(from: start, along: graph.successors).map { graph.names[$0] }
    }

    /// Every module that depends on `module`, directly or indirectly, sorted by name.
    /// These are the modules that rebuild when `module` changes.
    public func transitiveDependents(of module: String) -> [String] {
        let graph = IndexedGraph(self)
        guard let start = graph.indexOf[module] else { return [] }
        return graph.reachable(from: start, along: graph.predecessors).map { graph.names[$0] }
    }
}
