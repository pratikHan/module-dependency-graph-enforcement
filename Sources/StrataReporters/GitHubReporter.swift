import StrataCore
import StrataRules

/// GitHub Actions workflow commands (FR-20). Each violation becomes an annotation that
/// GitHub shows on the pull request, at the offending line:
///
///     ::error file=Sources/Search/Search.swift,line=3,title=Strata: features-isolated::SearchFeature → ProfileFeature: …
///
/// Followed by the plain summary, so the log still ends with the outcome.
public struct GitHubReporter: Reporter {
    public init() {}

    public func render(_ report: Report) -> String {
        let prefix = report.repositoryPathPrefix
        var lines: [String] = []

        for diagnostic in report.diagnostics + report.unusedExceptionWarnings {
            var properties = ["title": "Strata"]
            if let file = diagnostic.file { properties["file"] = prefix + file }
            if let line = diagnostic.line { properties["line"] = String(line) }
            lines.append(command(diagnostic.severity == .error ? "error" : "warning", properties, diagnostic.message))
        }

        for violation in report.result.violations {
            let locations = report.locations(of: violation)
            var properties = ["title": "Strata: \(violation.ruleID)"]
            if let first = locations.first {
                properties["file"] = prefix + first.file
                if let line = first.line { properties["line"] = String(line) }
            }
            let title = violation.cycle?.joined(separator: " → ")
                ?? [violation.from, violation.to].compactMap { $0 }.joined(separator: " → ")
            var message = "\(title): \(violation.reason)"
            if let hint = violation.hint { message += "\n" + hint }
            // An annotation sits at one place; list the others (e.g. the rest of a cycle) in the text.
            let others = locations.dropFirst().map { location in location.line.map { "\(prefix + location.file):\($0)" } ?? prefix + location.file }
            if !others.isEmpty { message += "\nAlso: " + others.joined(separator: ", ") }
            lines.append(command(violation.severity == .error ? "error" : "warning", properties, message))
        }

        let text = TextReporter(useColor: false)
        lines += report.comparisons.map(text.render)
        lines.append(text.summary(report))
        return lines.joined(separator: "\n") + "\n"
    }

    /// `::name key=value,…::message`, escaped the way GitHub's own toolkit does it.
    func command(_ name: String, _ properties: [String: String], _ message: String) -> String {
        let order = ["file", "line", "title"]
        let rendered = order.compactMap { key in properties[key].map { "\(key)=\(escapeProperty($0))" } }
        return "::\(name) \(rendered.joined(separator: ","))::\(escapeData(message))"
    }

    func escapeData(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }

    func escapeProperty(_ text: String) -> String {
        escapeData(text)
            .replacingOccurrences(of: ":", with: "%3A")
            .replacingOccurrences(of: ",", with: "%2C")
    }
}
