/// Turns a report into text in one output format.
public protocol Reporter: Sendable {
    func render(_ report: Report) -> String
}

/// The output formats `strata check` supports (FR-19, FR-20).
public enum ReportFormat: String, CaseIterable, Sendable {
    /// For people, in a terminal or CI log.
    case text
    /// Everything, for scripts and dashboards.
    case json
    /// SARIF 2.1.0, for GitHub code scanning and other static-analysis viewers.
    case sarif
    /// JUnit XML, for CI systems that display test results.
    case junit
    /// GitHub Actions workflow commands: annotations on the pull request.
    case github
    /// `path:line: error: message` lines, which Xcode shows as issues (Run Script build
    /// phases, the Xcode plugin) and most editors and terminals make clickable.
    case xcode

    /// The reporter for this format. Color only applies to text.
    public func reporter(useColor: Bool = false) -> any Reporter {
        switch self {
        case .text: TextReporter(useColor: useColor)
        case .json: JSONReporter()
        case .sarif: SARIFReporter()
        case .junit: JUnitReporter()
        case .github: GitHubReporter()
        case .xcode: XcodeReporter()
        }
    }
}
