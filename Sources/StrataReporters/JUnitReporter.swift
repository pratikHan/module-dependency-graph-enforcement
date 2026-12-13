import StrataRules

/// JUnit XML (FR-20), which most CI systems can display as test results.
///
/// Each rule that ran is a test suite. A rule without violations has one passing test
/// case, so a clean run shows "7 tests, 0 failures" rather than nothing. Each violation is
/// a test case: errors are failures; warnings pass, with the warning in `<system-out>`,
/// because JUnit has no notion of a warning and a failure count should match the exit code.
public struct JUnitReporter: Reporter {
    public init() {}

    public func render(_ report: Report) -> String {
        let byRule = Dictionary(grouping: report.result.violations, by: \.ruleID)
        let prefix = report.repositoryPathPrefix
        var suites: [String] = []
        var totalTests = 0
        var totalFailures = 0

        for rule in report.allRules {
            let violations = byRule[rule.id] ?? []
            let failures = violations.filter { $0.severity == .error }.count
            let tests = max(1, violations.count)
            totalTests += tests
            totalFailures += failures

            var lines = [#"  <testsuite name="\#(escape(rule.id))" tests="\#(tests)" failures="\#(failures)" errors="0" skipped="0">"#]
            if violations.isEmpty {
                lines.append(#"    <testcase classname="strata.\#(escape(rule.id))" name="\#(escape(rule.description))"/>"#)
            }
            for violation in violations {
                let locations = report.locations(of: violation)
                let file = locations.first.map { #" file="\#(escape(prefix + $0.file))""# } ?? ""
                let line = locations.first?.line.map { #" line="\#($0)""# } ?? ""
                let name = violation.cycle?.joined(separator: " → ")
                    ?? [violation.from, violation.to].compactMap { $0 }.joined(separator: " → ")
                let details = ([violation.reason] + (violation.hint.map { [$0] } ?? [])
                    + locations.map { location in location.line.map { "\(prefix + location.file):\($0)" } ?? prefix + location.file })
                    .joined(separator: "\n")

                lines.append(#"    <testcase classname="strata.\#(escape(rule.id))" name="\#(escape(name))"\#(file)\#(line)>"#)
                if violation.severity == .error {
                    lines.append(#"      <failure type="\#(escape(rule.id))" message="\#(escape(violation.reason))">\#(escape(details))</failure>"#)
                } else {
                    lines.append("      <system-out>\(escape("warning: " + details))</system-out>")
                }
                lines.append("    </testcase>")
            }
            lines.append("  </testsuite>")
            suites.append(lines.joined(separator: "\n"))
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuites name="strata" tests="\(totalTests)" failures="\(totalFailures)" errors="0">
        \(suites.joined(separator: "\n"))
        </testsuites>

        """
    }

    /// Escapes text for XML content and double-quoted attributes. (`'` is left alone: it only
    /// needs escaping inside single-quoted attributes, which we never write.)
    func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
