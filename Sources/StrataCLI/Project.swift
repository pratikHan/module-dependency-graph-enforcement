import Foundation
import StrataCore
import StrataImports
import StrataRules
import StrataSPM

/// Exit codes (FR-10).
enum Exit {
    /// No error-level violations.
    static let success: Int32 = 0
    /// Error-level violations (or warnings with --strict).
    static let violations: Int32 = 1
    /// Strata couldn't do its job: bad config, unreadable project, broken manifest.
    static let failure: Int32 = 2
}

/// Reading a repository: the steps `check` and `init` share.
struct Project {
    let root: URL

    init(path: String) throws {
        let root = URL(fileURLWithPath: path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            Output.error("Not a directory: \(path)")
            throw Failure()
        }
        self.root = root
    }

    /// The config, the file it came from (relative to the root; nil for defaults), and any warnings.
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

    /// The module graph: manifests (step 2) plus imports (step 3). Errors are printed and stop the run.
    func extract(excluding excluded: [String] = []) async throws -> ExtractionResult {
        var result = try await SPMExtractor(excludedPaths: excluded).extract(root: root)
        ImportScanner().addImports(to: &result, root: root)
        if result.diagnostics.contains(where: { $0.severity == .error }) {
            Output.printDiagnostics(result.diagnostics)
            throw Failure()
        }
        return result
    }
}

/// Strata couldn't run. The reason has already been printed.
struct Failure: Error {}
