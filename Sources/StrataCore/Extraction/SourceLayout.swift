/// Where a module's source files live, so the import scanner knows which files to read.
public struct SourceLayout: Hashable, Sendable, Codable {
    public var module: String
    /// The module's source directory, relative to the repository root.
    public var directory: String
    /// Paths inside `directory` that belong to something else and must be skipped.
    public var excludedPaths: [String]
    /// When set, only these paths inside `directory` are sources. Nil means all of it.
    public var sourcePaths: [String]?

    public init(module: String, directory: String, excludedPaths: [String] = [], sourcePaths: [String]? = nil) {
        self.module = module
        self.directory = directory
        self.excludedPaths = excludedPaths
        self.sourcePaths = sourcePaths
    }
}
