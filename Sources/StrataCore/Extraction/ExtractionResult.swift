/// What an extractor learned about a project.
public struct ExtractionResult: Sendable {
    public var graph: ModuleGraph
    /// Source directories of first-party modules, sorted by module name.
    public var sources: [SourceLayout]
    public var diagnostics: [Diagnostic]
    /// The manifest that declares each first-party module, relative to the repository root.
    /// Reports point here for problems without an import line, like an unused dependency.
    public var manifests: [String: String]
    /// Products of the local Swift packages found (SPM extractor).
    public var products: [PackageProduct]
    /// Dependencies on local package products that this extractor couldn't resolve to
    /// modules itself (Xcode extractor). The project extractor resolves them against `products`.
    public var productDependencies: [ProductDependency]

    public init(
        graph: ModuleGraph = ModuleGraph(),
        sources: [SourceLayout] = [],
        diagnostics: [Diagnostic] = [],
        manifests: [String: String] = [:],
        products: [PackageProduct] = [],
        productDependencies: [ProductDependency] = []
    ) {
        self.graph = graph
        self.sources = sources
        self.diagnostics = diagnostics
        self.manifests = manifests
        self.products = products
        self.productDependencies = productDependencies
    }
}

/// A product of a local Swift package: what depending on it gives you.
public struct PackageProduct: Hashable, Sendable, Codable {
    /// The package's directory, relative to the repository root ("" for the root).
    public var package: String
    public var packageName: String
    public var name: String
    public var modules: [String]

    public init(package: String, packageName: String, name: String, modules: [String]) {
        self.package = package
        self.packageName = packageName
        self.name = name
        self.modules = modules
    }
}

/// "`from` depends on product `product` of a local package", not yet resolved to modules.
public struct ProductDependency: Hashable, Sendable, Codable {
    public var from: String
    public var product: String
    /// Directories (relative to the root) of the local packages the product may come
    /// from. Empty when unknown: then any local package's product of that name matches.
    public var packages: [String]

    public init(from: String, product: String, packages: [String]) {
        self.from = from
        self.product = product
        self.packages = packages
    }
}
