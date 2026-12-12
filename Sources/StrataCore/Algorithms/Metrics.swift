/// Health metrics for one module (FR-16).
public struct ModuleMetrics: Hashable, Sendable, Codable {
    public let module: String
    /// Afferent coupling (Ca): how many modules depend on this one directly.
    public let fanIn: Int
    /// Efferent coupling (Ce): how many modules this one depends on directly.
    public let fanOut: Int
    /// Ce / (Ca + Ce), from 0 (stable: only depended on) to 1 (unstable: only depends on
    /// others). Nil for a module with no edges at all.
    public let instability: Double?
    /// Edges on the longest dependency chain below this module. Leaves are 0; modules in
    /// a cycle share their cycle's depth.
    public let depth: Int
    /// How many modules this one depends on, directly or indirectly.
    public let transitiveDependencyCount: Int
    /// How many modules depend on this one, directly or indirectly:
    /// "changing this module rebuilds N modules".
    public let rebuildImpact: Int

    public init(
        module: String,
        fanIn: Int,
        fanOut: Int,
        instability: Double?,
        depth: Int,
        transitiveDependencyCount: Int,
        rebuildImpact: Int
    ) {
        self.module = module
        self.fanIn = fanIn
        self.fanOut = fanOut
        self.instability = instability
        self.depth = depth
        self.transitiveDependencyCount = transitiveDependencyCount
        self.rebuildImpact = rebuildImpact
    }
}

extension ModuleGraph {
    /// Metrics for every module, sorted by module name.
    public func metrics() -> [ModuleMetrics] {
        let graph = IndexedGraph(self)
        let condensation = Condensation(graph)
        let depth = condensation.depths()

        return graph.names.indices.map { module in
            let fanOut = graph.successors[module].count
            let fanIn = graph.predecessors[module].count
            return ModuleMetrics(
                module: graph.names[module],
                fanIn: fanIn,
                fanOut: fanOut,
                instability: fanIn + fanOut == 0 ? nil : Double(fanOut) / Double(fanIn + fanOut),
                depth: depth[condensation.componentOf[module]],
                transitiveDependencyCount: graph.reachable(from: module, along: graph.successors).count,
                rebuildImpact: graph.reachable(from: module, along: graph.predecessors).count
            )
        }
    }
}
