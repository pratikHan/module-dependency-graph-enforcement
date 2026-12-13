import StrataCore
import StrataRules

/// The compiler's diagnostic format, which Xcode turns into issues in the Issue navigator
/// and in the source editor (FR-26):
///
///     /path/to/Sources/Feature/A.swift:3: error: features-isolated: SearchFeature → ProfileFeature: 'features' must not depend on 'features'.
///
/// Use it in a Run Script build phase (`strata check --format xcode`), so violations
/// show up while building. Paths are absolute when the root is known.
public struct XcodeReporter: Reporter {
    public init() {}

    public func render(_ report: Report) -> String {
        let root = report.rootDirectory.map { $0.hasSuffix("/") ? $0 : $0 + "/" } ?? ""
        func location(_ file: String?, _ line: Int?) -> String {
            guard let file else { return "" }
            return root + file + (line.map { ":\($0)" } ?? "") + ": "
        }

        var lines: [String] = []
        for diagnostic in report.diagnostics + report.unusedExceptionWarnings {
            lines.append(location(diagnostic.file, diagnostic.line) + "\(diagnostic.severity.rawValue): \(diagnostic.message)")
        }
        for violation in report.result.violations {
            let title = violation.cycle?.joined(separator: " → ")
                ?? [violation.from, violation.to].compactMap { $0 }.joined(separator: " → ")
            var message = "\(violation.ruleID): \(title): \(violation.reason)"
            if let hint = violation.hint { message += " " + hint }
            let place = report.locations(of: violation).first
            lines.append(location(place?.file, place?.line) + "\(violation.severity == .error ? "error" : "warning"): \(message)")
        }
        lines.append(TextReporter(useColor: false).summary(report))
        return lines.joined(separator: "\n") + "\n"
    }
}
