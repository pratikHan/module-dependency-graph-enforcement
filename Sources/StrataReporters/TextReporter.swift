import StrataCore
import StrataRules

/// Human-readable terminal output (FR-19): violations grouped by rule, errors first, each
/// with the reason and the offending `import` lines.
///
///     ✗ features-isolated · error · 1
///       Features must talk to each other through *Interface modules.
///
///       SearchFeature → ProfileFeature
///         'features' must not depend on 'features'.
///         Sources/SearchFeature/SearchScreen.swift:3
///
///     ✗ 1 error in 8 modules (11 dependencies)
public struct TextReporter: Reporter {
    public var useColor: Bool

    public init(useColor: Bool) {
        self.useColor = useColor
    }

    public func render(_ report: Report) -> String {
        var sections: [String] = []

        if report.configFile == nil {
            sections.append(style("No strata.yml found, so only the built-in checks ran. Run `strata init` to create one.", .dim))
        }
        if !report.diagnostics.isEmpty {
            sections.append(report.diagnostics.map(render(_:)).joined(separator: "\n"))
        }

        // One section per rule; errors before warnings, then by rule id.
        let byRule = Dictionary(grouping: report.result.violations, by: \.ruleID)
        let rules = byRule.keys.sorted { a, b in
            let (severityA, severityB) = (byRule[a]![0].severity, byRule[b]![0].severity)
            return severityA != severityB ? severityA == .error : a < b
        }
        for rule in rules {
            sections.append(render(rule: rule, byRule[rule]!, in: report))
        }

        let result = report.result
        if !result.exempted.isEmpty {
            let count = result.exempted.count
            let file = report.configFile ?? "strata.yml"
            sections.append(style("\(count) violation\(count == 1 ? " is" : "s are") exempted by exceptions in \(file).", .dim))
        }
        if !result.unusedExceptions.isEmpty {
            var lines = [style("Exceptions that no longer match anything (the problem is gone, so remove them):", .yellow)]
            for exception in result.unusedExceptions {
                let location = [report.configFile ?? "strata.yml", exception.line.map(String.init)].compactMap { $0 }.joined(separator: ":")
                lines.append("  \(location): \(exception.from) → \(exception.to)")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        for comparison in report.comparisons {
            sections.append(render(comparison))
        }

        sections.append(summary(report))
        return sections.joined(separator: "\n\n") + "\n"
    }

    func render(_ comparison: Report.Comparison) -> String {
        let hidden = comparison.hiddenCount
        let violations = "\(hidden) violation\(hidden == 1 ? "" : "s")"
        switch comparison.source {
        case .baseline(let file):
            var lines: [String] = []
            if hidden > 0 {
                lines.append(style("\(violations) already recorded in \(file) \(hidden == 1 ? "is" : "are") hidden.", .dim))
            }
            if !comparison.fixed.isEmpty {
                let count = comparison.fixed.count
                lines.append(style(
                    "\(count) violation\(count == 1 ? "" : "s") recorded in \(file) \(count == 1 ? "is" : "are") fixed. Run `strata baseline` to remove \(count == 1 ? "it" : "them"):",
                    .green
                ))
                for entry in comparison.fixed {
                    lines.append("  \(entry.rule): " + [entry.from, entry.to].compactMap { $0 }.joined(separator: " → "))
                }
            }
            return lines.isEmpty ? style("No violations recorded in \(file) remain.", .dim) : lines.joined(separator: "\n")
        case .since(let ref, let commit):
            return style("Compared with \(ref) (\(commit)): \(violations) that already existed there \(hidden == 1 ? "is" : "are") hidden.", .dim)
        }
    }

    // MARK: - Parts

    func render(_ diagnostic: Diagnostic) -> String {
        let severity = diagnostic.severity == .error ? style("error", .red, .bold) : style("warning", .yellow, .bold)
        let location = [diagnostic.file, diagnostic.line.map(String.init)].compactMap { $0 }.joined(separator: ":")
        return (location.isEmpty ? "" : location + ": ") + severity + ": " + diagnostic.message
    }

    func render(rule: String, _ violations: [Violation], in report: Report) -> String {
        let isError = violations[0].severity == .error
        let marker = isError ? style("✗", .red, .bold) : style("!", .yellow, .bold)
        let severity = isError ? style("error", .red) : style("warning", .yellow)
        var lines = ["\(marker) \(style(rule, .bold)) · \(severity) · \(violations.count)"]
        if let hint = violations[0].hint {
            lines.append("  " + hint)
        }
        for violation in violations {
            lines.append("")
            lines.append("  " + style(title(of: violation), .bold))
            lines.append("    " + violation.reason)
            for (file, line) in report.locations(of: violation) {
                lines.append("    " + style(line.map { "\(file):\($0)" } ?? file, .dim))
            }
        }
        return lines.joined(separator: "\n")
    }

    func title(of violation: Violation) -> String {
        if let cycle = violation.cycle {
            return cycle.joined(separator: " → ")
        }
        return [violation.from, violation.to].compactMap { $0 }.joined(separator: " → ")
    }

    func summary(_ report: Report) -> String {
        let (errors, warnings) = (report.result.errorCount, report.result.warningCount)
        let scope = "in \(report.moduleCount) module\(report.moduleCount == 1 ? "" : "s") (\(report.dependencyCount) dependenc\(report.dependencyCount == 1 ? "y" : "ies"))"
        let new = report.comparisons.isEmpty ? "" : "new "
        if errors == 0 && warnings == 0 {
            return style("✓ No \(new)violations", .green, .bold) + " " + scope + "."
        }
        var counts: [String] = []
        if errors > 0 { counts.append(style("\(errors) \(new)error\(errors == 1 ? "" : "s")", .red, .bold)) }
        if warnings > 0 { counts.append(style("\(warnings) \(new)warning\(warnings == 1 ? "" : "s")", .yellow, .bold)) }
        let marker = errors > 0 ? style("✗", .red, .bold) : style("!", .yellow, .bold)
        return "\(marker) " + counts.joined(separator: ", ") + " " + scope + "."
    }

    // MARK: - Color

    enum Style: String {
        case bold = "1", dim = "2", red = "31", green = "32", yellow = "33"
    }

    /// Wraps `text` in ANSI escape codes, or returns it unchanged when color is off.
    func style(_ text: String, _ styles: Style...) -> String {
        guard useColor, !styles.isEmpty else { return text }
        return "\u{1B}[" + styles.map(\.rawValue).joined(separator: ";") + "m" + text + "\u{1B}[0m"
    }
}
