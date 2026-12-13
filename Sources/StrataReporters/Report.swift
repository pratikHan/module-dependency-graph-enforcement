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
    /// Every rule that ran, including those without violations (for SARIF and JUnit).
    public var rules: [RuleDescriptor]
    /// The manifest declaring each module, relative to the root. Violations without an
    /// import line (an unused dependency, a size limit) point to their module's manifest.
    public var manifests: [String: String]
    /// Where the checked directory sits inside its git repository, e.g. "ios/" or "".
    /// GitHub needs paths relative to the repository, so SARIF and annotations prepend it.
    public var repositoryPathPrefix: String
    /// The checked directory's absolute path. Xcode needs absolute paths to link issues to files.
    public var rootDirectory: String?

    public init(
        result: CheckResult,
        diagnostics: [Diagnostic] = [],
        configFile: String?,
        moduleCount: Int,
        dependencyCount: Int,
        comparisons: [Comparison] = [],
        rules: [RuleDescriptor] = [],
        manifests: [String: String] = [:],
        repositoryPathPrefix: String = "",
        rootDirectory: String? = nil
    ) {
        self.result = result
        self.diagnostics = diagnostics
        self.configFile = configFile
        self.moduleCount = moduleCount
        self.dependencyCount = dependencyCount
        self.comparisons = comparisons
        self.rules = rules
        self.manifests = manifests
        self.repositoryPathPrefix = repositoryPathPrefix
        self.rootDirectory = rootDirectory
    }

    /// Where to point for a violation: its import lines, or else the manifest of the module
    /// it's about (with no line).
    public func locations(of violation: Violation) -> [(file: String, line: Int?)] {
        if !violation.locations.isEmpty {
            return violation.locations.map { ($0.file, $0.line) }
        }
        return manifests[violation.from].map { [($0, nil)] } ?? []
    }

    /// Exceptions that exempted nothing, as warnings at their line in the config, for
    /// formats that show warnings in place (GitHub annotations, SARIF notifications).
    public var unusedExceptionWarnings: [Diagnostic] {
        result.unusedExceptions.map { exception in
            Diagnostic(
                .warning,
                "The exception \(exception.from) → \(exception.to) no longer matches anything. Remove it.",
                file: configFile ?? "strata.yml",
                line: exception.line
            )
        }
    }

    /// Rules for machine-readable output: every rule that ran, plus any rule that produced
    /// a violation without being listed, sorted by id.
    public var allRules: [RuleDescriptor] {
        var rules = Dictionary(self.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for violation in result.violations where rules[violation.ruleID] == nil {
            rules[violation.ruleID] = RuleDescriptor(
                id: violation.ruleID, description: violation.hint ?? "Rule '\(violation.ruleID)'.", severity: violation.severity
            )
        }
        return rules.values.sorted { $0.id < $1.id }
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
