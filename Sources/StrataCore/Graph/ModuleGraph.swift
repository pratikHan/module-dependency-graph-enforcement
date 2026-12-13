/// The merged dependency graph of a project: modules are nodes, dependencies are edges.
///
/// Extractors add what they find (declared dependencies from manifests, imports from
/// source). Facts about the same module or edge are merged, so extractors can run in any
/// order. Every accessor returns results sorted by module name, so output is
/// deterministic (NFR-5).
public struct ModuleGraph: Sendable, Equatable {
    private var modulesByName: [String: Module] = [:]
    private var outgoing: [String: [String: Dependency]] = [:]
    private var incoming: [String: Set<String>] = [:]

    public init(modules: [Module] = [], dependencies: [Dependency] = []) {
        for module in modules {
            add(module)
        }
        for dependency in dependencies {
            add(dependency)
        }
    }

    // MARK: - Reading

    public var modules: [Module] {
        modulesByName.values.sorted { $0.name < $1.name }
    }

    public var moduleNames: [String] {
        modulesByName.keys.sorted()
    }

    /// All edges, sorted by `from`, then `to`.
    public var dependencies: [Dependency] {
        moduleNames.flatMap { dependencies(of: $0) }
    }

    public var isEmpty: Bool { modulesByName.isEmpty }

    public subscript(name: String) -> Module? {
        modulesByName[name]
    }

    /// Direct dependencies of `module`, sorted by target name.
    public func dependencies(of module: String) -> [Dependency] {
        (outgoing[module] ?? [:]).values.sorted { $0.to < $1.to }
    }

    public func dependency(from: String, to: String) -> Dependency? {
        outgoing[from]?[to]
    }

    /// Modules that directly depend on `module`, sorted by name.
    public func dependents(of module: String) -> [String] {
        (incoming[module] ?? []).sorted()
    }

    // MARK: - Building

    /// Adds a module, or merges it into an existing module with the same name.
    public mutating func add(_ module: Module) {
        if let existing = modulesByName[module.name] {
            modulesByName[module.name] = existing.merged(with: module)
        } else {
            modulesByName[module.name] = module
        }
    }

    /// Adds an edge, or merges it into the existing edge between the same modules.
    ///
    /// Endpoints that aren't in the graph yet are added as `.unknown` modules; adding the
    /// real module later fills in the details. Self-edges are ignored.
    public mutating func add(_ dependency: Dependency) {
        guard dependency.from != dependency.to else { return }
        add(Module(name: dependency.from))
        add(Module(name: dependency.to))

        if let existing = outgoing[dependency.from]?[dependency.to] {
            outgoing[dependency.from]?[dependency.to] = existing.merged(with: dependency)
        } else {
            outgoing[dependency.from, default: [:]][dependency.to] = dependency
        }
        incoming[dependency.to, default: []].insert(dependency.from)
    }

    /// Records that the manifest of `from` declares a dependency on `to`, optionally
    /// through a product ("Package/Product").
    public mutating func addDeclaredDependency(from: String, to: String, product: String? = nil) {
        add(Dependency(from: from, to: to, isDeclared: true, products: product.map { [$0] } ?? []))
    }

    /// Records an `import to` statement in a source file of `from`.
    public mutating func addImport(from: String, to: String, at location: SourceLocation, isReexported: Bool = false) {
        add(Dependency(from: from, to: to, importLocations: [location], isReexported: isReexported))
    }

    /// A copy containing only the matching modules and the matching edges between them.
    ///
    /// For example `graph.subgraph(dependencies: \.isDeclared)` keeps only manifest edges,
    /// and `graph.subgraph(modules: \.isFirstParty)` drops external modules.
    public func subgraph(
        modules includeModule: (Module) -> Bool = { _ in true },
        dependencies includeDependency: (Dependency) -> Bool = { _ in true }
    ) -> ModuleGraph {
        var result = ModuleGraph()
        for module in modules where includeModule(module) {
            result.add(module)
        }
        for dependency in dependencies
        where includeDependency(dependency)
            && result.modulesByName[dependency.from] != nil
            && result.modulesByName[dependency.to] != nil
        {
            result.add(dependency)
        }
        return result
    }
}
