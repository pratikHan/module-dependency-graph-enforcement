import StrataCore
import StrataRules

/// Everything a reporter needs to describe one `strata check` run.
public struct Report: Sendable {
    public var result: CheckResult
    /// Problems found while reading the project and the config (warnings only; errors stop the run).
    public var diagnostics: [Diagnostic]
    /// The config file used, relative to the root, or nil when running with defaults.
    public var configFile: String?
    /// First-party modules checked.
    public var moduleCount: Int
    /// Dependencies of first-party modules checked.
    public var dependencyCount: Int
    /// Comparisons that hid already-known violations: a baseline file, `--since`, or both.
    /// When present, `result.violations` holds only the new violations.
    public var comparisons: [Comparison]

    public init(
        result: CheckResult,
        diagnostics: [Diagnostic] = [],
        configFile: String?,
        moduleCount: Int,
        dependencyCount: Int,
        comparisons: [Comparison] = []
    ) {
        self.result = result
        self.diagnostics = diagnostics
        self.configFile = configFile
        self.moduleCount = moduleCount
        self.dependencyCount = dependencyCount
        self.comparisons = comparisons
    }

    /// What one comparison hid.
    public struct Comparison: Sendable {
        public enum Source: Sendable {
            /// A baseline file, relative to the root.
            case baseline(file: String)
            /// `--since`: the ref as given, and the commit it was compared with.
            case since(ref: String, commit: String)
        }

        public var source: Source
        /// Violations hidden because they were already known.
        public var hiddenCount: Int
        /// Baseline entries that no longer occur (baselines only).
        public var fixed: [Baseline.Entry]

        public init(source: Source, hiddenCount: Int, fixed: [Baseline.Entry] = []) {
            self.source = source
            self.hiddenCount = hiddenCount
            self.fixed = fixed
        }
    }
}
