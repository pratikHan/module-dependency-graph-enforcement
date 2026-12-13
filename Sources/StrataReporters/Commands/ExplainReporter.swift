import StrataCore
import StrataRules

/// `strata explain A B` (FR-18): every way A depends on B, and how each step is known.
///
///     SearchFeature depends on Domain in 2 ways:
///
///       SearchFeature → SearchInterface → Domain
///         SearchFeature → SearchInterface   declared and imported (Sources/SearchFeature/Search.swift:3)
///         SearchInterface → Domain          declared and imported (Sources/SearchInterface/Service.swift:1)
public struct ExplainReporter: Sendable {
    public init() {}

    public func render(from: String, to: String, in graph: ModuleGraph, limit: Int, violations: [Violation] = []) -> String {
        let result = graph.paths(from: from, to: to, limit: limit)
        guard !result.paths.isEmpty else {
            var text = "'\(from)' doesn't depend on '\(to)', directly or indirectly."
            if graph.shortestPath(from: to, to: from) != nil {
                text += "\nBut '\(to)' depends on '\(from)': try `strata explain \(to) \(from)`."
            }
            return text + "\n"
        }

        let count = result.paths.count
        let ways = result.isTruncated ? "more than \(count) ways (showing \(count))" : "\(count) way\(count == 1 ? "" : "s")"
        var lines = ["'\(from)' depends on '\(to)' in \(ways):"]
        for path in result.paths {
            lines.append("")
            lines.append("  " + path.joined(separator: " → "))
            let steps = zip(path, path.dropFirst()).map { ($0, $1) }
            let width = steps.map { "\($0) → \($1)".count }.max() ?? 0
            for (a, b) in steps {
                let label = "\(a) → \(b)"
                var line = "    " + label + String(repeating: " ", count: width - label.count + 3) + describe(graph.dependency(from: a, to: b)!)
                let broken = violations.filter { violation in violation.edges.contains { $0.from == a && $0.to == b } }.map(\.ruleID)
                if !broken.isEmpty { line += "  ✗ " + broken.joined(separator: ", ") }
                lines.append(line)
            }
        }
        if result.isTruncated {
            lines += ["", "There are more paths. Use --limit to see more."]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func describe(_ dependency: Dependency) -> String {
        let how: String
        switch (dependency.isDeclared, dependency.isImported) {
        case (true, true): how = "declared and imported"
        case (false, true): how = "imported, not declared"
        default: how = "declared, not imported"
        }
        guard let first = dependency.importLocations.first else { return how }
        let more = dependency.importLocations.count > 1 ? ", +\(dependency.importLocations.count - 1) more" : ""
        return "\(how) (\(first)\(more))"
    }
}
