/// What an extractor learned about a project.
public struct ExtractionResult: Sendable {
    public var graph: ModuleGraph
    /// Source directories of first-party modules, sorted by module name.
    public var sources: [SourceLayout]
    public var diagnostics: [Diagnostic]

    public init(graph: ModuleGraph = ModuleGraph(), sources: [SourceLayout] = [], diagnostics: [Diagnostic] = []) {
        self.graph = graph
        self.sources = sources
        self.diagnostics = diagnostics
    }
}
