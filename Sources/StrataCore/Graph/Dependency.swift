/// A position in a source file, used to point violations at the offending `import`.
public struct SourceLocation: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    /// Path relative to the repository root.
    public var file: String
    /// 1-based line number.
    public var line: Int

    public init(file: String, line: Int) {
        self.file = file
        self.line = line
    }

    public static func < (lhs: SourceLocation, rhs: SourceLocation) -> Bool {
        (lhs.file, lhs.line) < (rhs.file, rhs.line)
    }

    public var description: String { "\(file):\(line)" }
}

/// An edge in the module graph: `from` depends on `to`.
///
/// One edge records both kinds of evidence (FR-4): whether the manifest declares the
/// dependency, and where source files import it.
public struct Dependency: Hashable, Sendable, Codable {
    public var from: String
    public var to: String
    /// The manifest (Package.swift / project file) lists this dependency.
    public var isDeclared: Bool
    /// Every `import` of `to` inside `from`, sorted and without duplicates.
    public private(set) var importLocations: [SourceLocation]
    /// Some import of `to` is `@_exported`, so modules that import `from` see `to` too.
    public var isReexported: Bool
    /// Products whose declaration created this edge, as "Package/Product". A product with
    /// several modules creates several edges that share the product.
    public var products: Set<String>

    public init(
        from: String,
        to: String,
        isDeclared: Bool = false,
        importLocations: [SourceLocation] = [],
        isReexported: Bool = false,
        products: Set<String> = []
    ) {
        self.from = from
        self.to = to
        self.isDeclared = isDeclared
        self.importLocations = Array(Set(importLocations)).sorted()
        self.isReexported = isReexported
        self.products = products
    }

    public var isImported: Bool { !importLocations.isEmpty }

    /// Imported but not declared: it only builds because of build order or re-exports.
    public var isImplicit: Bool { isImported && !isDeclared }

    /// Declared but never imported. Only meaningful once sources have been scanned.
    public var isUnused: Bool { isDeclared && !isImported }

    func merged(with other: Dependency) -> Dependency {
        Dependency(
            from: from,
            to: to,
            isDeclared: isDeclared || other.isDeclared,
            importLocations: importLocations + other.importLocations,
            isReexported: isReexported || other.isReexported,
            products: products.union(other.products)
        )
    }
}
