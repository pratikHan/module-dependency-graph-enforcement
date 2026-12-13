import StrataCore
import StrataRules

/// What the graph exports draw: a (possibly filtered) graph, its layers, and the
/// violations to highlight (FR-21).
public struct GraphDocument: Sendable {
    public var title: String
    public var graph: ModuleGraph
    /// Layer names, top first. Empty when the config has no layers.
    public var layers: [String]
    public var layerOfModule: [String: Int]
    public var groupsOfModule: [String: [String]]
    /// Violations whose edges are in `graph`.
    public var violations: [Violation]
    /// Violations left out because their modules aren't drawn (system frameworks,
    /// external packages, or outside `--focus`), so a summary can say they exist.
    public var hiddenViolationCount: Int

    public init(
        title: String,
        graph: ModuleGraph,
        layers: [String] = [],
        layerOfModule: [String: Int] = [:],
        groupsOfModule: [String: [String]] = [:],
        violations: [Violation] = []
    ) {
        self.title = title
        self.graph = graph
        self.layers = layers
        self.layerOfModule = layerOfModule
        self.groupsOfModule = groupsOfModule
        let names = Set(graph.moduleNames)
        self.violations = violations.filter { violation in
            violation.edges.contains { names.contains($0.from) && ($0.to.map(names.contains) ?? true) }
        }
        self.hiddenViolationCount = violations.count - self.violations.count
    }

    /// How a dependency is known: drawn as the line style.
    public enum Evidence: String, Sendable {
        /// Declared and imported: solid.
        case declaredAndImported
        /// Imported without being declared: dashed.
        case importedOnly
        /// Declared, never imported: dotted.
        case declaredOnly

        init(_ dependency: Dependency) {
            switch (dependency.isDeclared, dependency.isImported) {
            case (true, false): self = .declaredOnly
            case (false, true): self = .importedOnly
            default: self = .declaredAndImported
            }
        }
    }

    /// What the rules say about a dependency: drawn as the color.
    public enum Verdict: String, Sendable {
        case cycle, error, warning, fine
    }

    public func evidence(of dependency: Dependency) -> Evidence {
        Evidence(dependency)
    }

    /// Violations on the edge `from → to`, including cycles that pass through it.
    public func violations(from: String, to: String) -> [Violation] {
        violations.filter { violation in violation.edges.contains { $0.from == from && $0.to == to } }
    }

    public func verdict(of dependency: Dependency) -> Verdict {
        let found = violations(from: dependency.from, to: dependency.to)
        if found.contains(where: { $0.cycle != nil }) { return .cycle }
        if found.contains(where: { $0.severity == .error }) { return .error }
        if !found.isEmpty { return .warning }
        return .fine
    }

    /// Modules in a cycle, for highlighting nodes.
    public var modulesInCycles: Set<String> {
        Set(violations.compactMap(\.cycle).flatMap { $0 })
    }
}
