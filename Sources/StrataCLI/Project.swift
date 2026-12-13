import Foundation
import StrataCore
import StrataProject
import StrataRules

/// Exit codes (FR-10).
enum Exit {
    /// No error-level violations.
    static let success: Int32 = 0
    /// Error-level violations (or warnings with --strict).
    static let violations: Int32 = 1
    /// Strata couldn't do its job: bad config, unreadable project, broken manifest.
    static let failure: Int32 = 2
}

/// Strata couldn't run. The reason has already been printed.
struct Failure: Error {}

/// The graph of one directory and what the rules say about it.
struct Analysis {
    var graph: ModuleGraph
    var resolved: ResolvedConfig
    var result: CheckResult
    /// The manifest declaring each module, for reports.
    var manifests: [String: String]
    /// Warnings from extraction and config resolution.
    var warnings: [Diagnostic]
    /// Problems that make the result unreliable, such as a manifest that didn't load.
    var errors: [Diagnostic]

    /// Extracts the graph of `root` (steps 2, 3, 8), resolves `config` against it (step 4) and
    /// checks the rules (step 5). Used for the project, and for an older copy of it with `--since`.
    static func run(root: URL, config: StrataConfig, configFile: String?) async throws -> Analysis {
        let extraction = try await ProjectExtractor(excludedPaths: config.exclude).extract(root: root)
        let (resolved, resolveDiagnostics) = ResolvedConfig.resolve(config, against: extraction.graph, file: configFile ?? "strata.yml")
        let diagnostics = extraction.diagnostics + resolveDiagnostics
        return Analysis(
            graph: extraction.graph,
            resolved: resolved,
            result: RuleEngine.check(extraction.graph, against: resolved),
            manifests: extraction.manifests,
            warnings: diagnostics.filter { $0.severity == .warning },
            errors: diagnostics.filter { $0.severity == .error }
        )
    }
}

/// The repository a command works on.
struct Project {
    let root: URL

    init(path: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        // In an Xcode Run Script phase with User Script Sandboxing on (the default for new
        // projects), a script may only read the files listed as its inputs. Strata reads the
        // whole repository, so it would see part of it, or nothing, and report nonsense.
        if environment["ENABLE_USER_SCRIPT_SANDBOXING"] == "YES" {
            Output.error("Xcode's User Script Sandboxing stops Strata from reading the project. Turn it off for the target that runs Strata: Build Settings → User Script Sandboxing → No (ENABLE_USER_SCRIPT_SANDBOXING = NO).")
            throw Failure()
        }
        let root = URL(fileURLWithPath: path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            Output.error("Not a directory: \(path)")
            throw Failure()
        }
        self.root = root
    }

    /// The config, the file it came from (nil for defaults), and any warnings.
    /// Errors are printed and stop the run.
    func loadConfig(path: String?) throws -> (config: StrataConfig, file: String?, warnings: [Diagnostic]) {
        let url: URL
        if let path {
            url = URL(fileURLWithPath: path).standardizedFileURL
        } else if let found = ConfigLoader.find(in: root) {
            url = found
        } else {
            return (StrataConfig(), nil, [])
        }
        let (config, diagnostics) = ConfigLoader.load(from: url)
        guard let config else {
            Output.printDiagnostics(diagnostics)
            throw Failure()
        }
        return (config, url.lastPathComponent, diagnostics)
    }

    /// Analyzes the project. Errors are printed and stop the run: with modules missing
    /// from the graph, a clean result would be a lie.
    func analyze(config: StrataConfig, configFile: String?) async throws -> Analysis {
        let analysis = try await Analysis.run(root: root, config: config, configFile: configFile)
        if !analysis.errors.isEmpty {
            Output.printDiagnostics(analysis.errors)
            throw Failure()
        }
        return analysis
    }

    /// The module the user typed, or a printed error (with a suggestion) and a failure.
    static func module(_ name: String, in graph: ModuleGraph) throws -> String {
        if graph[name] != nil { return name }
        let suggestion = Suggestion.closest(to: name, among: graph.moduleNames).map { " Did you mean '\($0)'?" } ?? ""
        Output.error("No module named '\(name)'.\(suggestion)")
        throw Failure()
    }

    /// The modules and edges `check` reports on: first-party modules and their dependencies.
    static func scope(of graph: ModuleGraph) -> (modules: Int, dependencies: Int) {
        let firstParty = graph.modules.filter(\.isFirstParty).map(\.name)
        return (firstParty.count, firstParty.reduce(0) { $0 + graph.dependencies(of: $1).count })
    }
}
