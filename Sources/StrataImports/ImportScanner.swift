import Foundation
import StrataCore

/// The imports found in one source file.
public struct ScannedFile: Hashable, Sendable, Codable {
    /// The module the file belongs to.
    public var module: String
    /// Path relative to the repository root.
    public var file: String
    public var imports: [ImportStatement]

    public init(module: String, file: String, imports: [ImportStatement]) {
        self.module = module
        self.file = file
        self.imports = imports
    }
}

public struct ImportScanResult: Sendable {
    /// Every scanned file, sorted by module, then path.
    public var files: [ScannedFile]
    public var diagnostics: [Diagnostic]

    public init(files: [ScannedFile], diagnostics: [Diagnostic]) {
        self.files = files
        self.diagnostics = diagnostics
    }

    /// Adds every import to `graph` as an edge with its source location, then marks
    /// imported SDK modules such as `UIKit` as `.system`.
    public func apply(to graph: inout ModuleGraph) {
        for file in files {
            for statement in file.imports {
                graph.addImport(
                    from: file.module,
                    to: statement.module,
                    at: SourceLocation(file: file.file, line: statement.line),
                    isReexported: statement.isExported
                )
            }
        }
        for module in graph.modules where module.origin == .unknown && SystemModules.contains(module.name) {
            graph.add(Module(name: module.name, kind: .library, origin: .system))
        }
    }
}

/// Finds the modules each first-party module actually imports (FR-3).
///
///     var result = try await SPMExtractor().extract(root: repo)
///     ImportScanner().addImports(to: &result, root: repo)
///     result.graph.dependencies.filter(\.isImplicit)   // imported but not declared
public struct ImportScanner: Sendable {
    /// Also scan Objective-C and C-family files (`.m`, `.mm`, `.h`, `.c`, …).
    public var includeObjectiveC: Bool

    public init(includeObjectiveC: Bool = true) {
        self.includeObjectiveC = includeObjectiveC
    }

    public static let swiftExtensions: Set<String> = ["swift"]
    public static let objectiveCExtensions: Set<String> = ["h", "m", "mm", "c", "cc", "cpp", "cxx", "hpp"]

    /// Imports in Swift source text.
    public static func swiftImports(in source: String) -> [ImportStatement] {
        SwiftImportLexer.imports(in: Array(source.utf8))
    }

    /// Imports in Objective-C or C-family source text.
    public static func objectiveCImports(in source: String) -> [ImportStatement] {
        ObjectiveCImportLexer.imports(in: source)
    }

    /// Scans `result.sources`, adds the imports to `result.graph`, and appends any diagnostics.
    public func addImports(to result: inout ExtractionResult, root: URL) {
        let scan = scan(root: root, sources: result.sources)
        scan.apply(to: &result.graph)
        result.diagnostics += scan.diagnostics
    }

    /// Scans the source files of every module in `sources`, in parallel.
    public func scan(root: URL, sources: [SourceLayout]) -> ImportScanResult {
        var diagnostics: [Diagnostic] = []
        var jobs: [(module: String, url: URL)] = []
        for layout in sources {
            let directory = root.appendingPathComponent(layout.directory)
            guard FileManager.default.fileExists(atPath: directory.path) else {
                diagnostics.append(Diagnostic(.warning, "Source directory of module '\(layout.module)' not found: \(layout.directory)"))
                continue
            }
            jobs += sourceFiles(of: layout, in: directory).map { (layout.module, $0) }
        }

        let jobList = jobs
        let results = ResultSlots<ScannedFile>(count: jobs.count)
        let failures = ResultSlots<Diagnostic>(count: jobs.count)
        DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
            let (module, url) = jobList[index]
            let path = url.relativePath(from: root)
            guard let data = FileManager.default.contents(atPath: url.path) else {
                failures[index] = Diagnostic(.warning, "Could not read source file.", file: path)
                return
            }
            let imports = Self.swiftExtensions.contains(url.pathExtension)
                ? SwiftImportLexer.imports(in: [UInt8](data))
                : ObjectiveCImportLexer.imports(in: String(decoding: data, as: UTF8.self))
            results[index] = ScannedFile(module: module, file: path, imports: imports)
        }

        let files = results.values.sorted { ($0.module, $0.file) < ($1.module, $1.file) }
        return ImportScanResult(files: files, diagnostics: diagnostics + failures.values)
    }

    /// Source files of one module: everything under its directory (or only its explicit
    /// `sources`), minus excluded paths and hidden files.
    func sourceFiles(of layout: SourceLayout, in directory: URL) -> [URL] {
        let extensions = includeObjectiveC ? Self.swiftExtensions.union(Self.objectiveCExtensions) : Self.swiftExtensions
        let excluded = layout.excludedPaths.map { directory.appendingPathComponent($0).standardizedFileURL.path }
        let isExcluded = { (url: URL) in
            let path = url.standardizedFileURL.path
            return excluded.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        let starts = layout.sourcePaths?.map { directory.appendingPathComponent($0) } ?? [directory]

        var files: [URL] = []
        for start in starts where !isExcluded(start) {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: start.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else {
                if extensions.contains(start.pathExtension) { files.append(start) }
                continue
            }
            let enumerator = FileManager.default.enumerator(
                at: start,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            while let url = enumerator?.nextObject() as? URL {
                if isExcluded(url) {
                    enumerator?.skipDescendants()
                } else if extensions.contains(url.pathExtension),
                          (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
                {
                    files.append(url)
                }
            }
        }
        return files.sorted { $0.path < $1.path }
    }
}

/// Fixed-size storage that concurrent iterations write into, one slot each.
private final class ResultSlots<Value>: @unchecked Sendable {
    private var storage: [Value?]
    private let lock = NSLock()

    init(count: Int) {
        storage = Array(repeating: nil, count: count)
    }

    subscript(index: Int) -> Value? {
        get { lock.withLock { storage[index] } }
        set { lock.withLock { storage[index] = newValue } }
    }

    var values: [Value] {
        lock.withLock { storage.compactMap { $0 } }
    }
}
