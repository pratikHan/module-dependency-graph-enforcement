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

    public init(result: CheckResult, diagnostics: [Diagnostic] = [], configFile: String?, moduleCount: Int, dependencyCount: Int) {
        self.result = result
        self.diagnostics = diagnostics
        self.configFile = configFile
        self.moduleCount = moduleCount
        self.dependencyCount = dependencyCount
    }
}
