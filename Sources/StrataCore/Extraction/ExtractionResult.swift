/// What an extractor learned about a project.
public struct ExtractionResult: Sendable {
    public var graph: ModuleGraph
    /// Source directories of first-party modules, sorted by module name.
    public var sources: [SourceLayout]
    public var diagnostics: [Diagnostic]
    /// The manifest that declares each first-party module, relative to the repository root.
    /// Reports point here for problems without an import line, like an unused dependency.
    public var manifests: [String: String]

    public init(
        graph: ModuleGraph = ModuleGraph(),
        sources: [SourceLayout] = [],
        diagnostics: [Diagnostic] = [],
        manifests: [String: String] = [:]
    ) {
        self.graph = graph
        self.sources = sources
        self.diagnostics = diagnostics
        self.manifests = manifests
    }
}
