import Foundation
import StrataCore

/// `strata diff` (FR-23): how the module graph changed between two versions.
/// Markdown is ready to paste into (or post as) a pull-request comment.
public struct DiffReporter: Sendable {
    public enum Format: String, CaseIterable, Sendable {
        case text, markdown, json
    }

    public init() {}

    /// - Parameters:
    ///   - old: label for the old version, e.g. "main (304fc38)".
    ///   - new: label for the new version, e.g. "the working tree".
    public func render(_ diff: GraphDiff, old: String, new: String, format: Format) -> String {
        switch format {
        case .text: renderText(diff, old: old, new: new)
        case .markdown: renderMarkdown(diff, old: old, new: new)
        case .json: renderJSON(diff, old: old, new: new)
        }
    }

    func how(_ dependency: Dependency) -> String {
        switch (dependency.isDeclared, dependency.isImported) {
        case (true, true): "declared and imported"
        case (false, true): "imported, not declared"
        default: "declared, not imported"
        }
    }

    func headline(_ diff: GraphDiff) -> String {
        guard !diff.isEmpty else { return "No changes to the module graph." }
        var parts: [String] = []
        func count(_ n: Int, _ singular: String, _ plural: String, _ verb: String) {
            if n > 0 { parts.append("\(n) \(n == 1 ? singular : plural) \(verb)") }
        }
        count(diff.addedDependencies.count, "dependency", "dependencies", "added")
        count(diff.removedDependencies.count, "dependency", "dependencies", "removed")
        count(diff.changedDependencies.count, "dependency", "dependencies", "changed")
        count(diff.addedModules.count, "module", "modules", "added")
        count(diff.removedModules.count, "module", "modules", "removed")
        return parts.joined(separator: ", ") + "."
    }

    func renderText(_ diff: GraphDiff, old: String, new: String) -> String {
        var lines = ["Module graph changes from \(old) to \(new):", "", headline(diff)]
        if !diff.addedModules.isEmpty || !diff.removedModules.isEmpty {
            lines.append("")
            lines += diff.addedModules.map { "  + module \($0)" }
            lines += diff.removedModules.map { "  - module \($0)" }
        }
        if !diff.addedDependencies.isEmpty || !diff.removedDependencies.isEmpty || !diff.changedDependencies.isEmpty {
            lines.append("")
            lines += diff.addedDependencies.map { "  + \($0.from) → \($0.to)  (\(how($0)))" }
            lines += diff.removedDependencies.map { "  - \($0.from) → \($0.to)  (was \(how($0)))" }
            lines += diff.changedDependencies.map { "  ~ \($0.new.from) → \($0.new.to)  (was \(how($0.old)), now \(how($0.new)))" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func renderMarkdown(_ diff: GraphDiff, old: String, new: String) -> String {
        var lines = ["### Module graph changes", "", "From \(old) to \(new): **\(headline(diff))**"]
        let rows = diff.addedDependencies.map { "| ➕ | `\($0.from)` → `\($0.to)` | \(how($0)) |" }
            + diff.removedDependencies.map { "| ➖ | `\($0.from)` → `\($0.to)` | was \(how($0)) |" }
            + diff.changedDependencies.map { "| ✏️ | `\($0.new.from)` → `\($0.new.to)` | was \(how($0.old)), now \(how($0.new)) |" }
        if !rows.isEmpty {
            lines += ["", "| | Dependency | |", "|---|---|---|"] + rows
        }
        if !diff.addedModules.isEmpty {
            lines += ["", "**Modules added:** " + diff.addedModules.map { "`\($0)`" }.joined(separator: ", ")]
        }
        if !diff.removedModules.isEmpty {
            lines += ["", "**Modules removed:** " + diff.removedModules.map { "`\($0)`" }.joined(separator: ", ")]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    struct Output: Encodable {
        struct Edge: Encodable {
            var from: String
            var to: String
            var declared: Bool
            var imported: Bool
        }

        struct Change: Encodable {
            var from: String
            var to: String
            var old: Edge
            var new: Edge
        }

        var old: String
        var new: String
        var addedModules: [String]
        var removedModules: [String]
        var addedDependencies: [Edge]
        var removedDependencies: [Edge]
        var changedDependencies: [Change]
    }

    func renderJSON(_ diff: GraphDiff, old: String, new: String) -> String {
        let edge = { (d: Dependency) in Output.Edge(from: d.from, to: d.to, declared: d.isDeclared, imported: d.isImported) }
        let output = Output(
            old: old, new: new, addedModules: diff.addedModules, removedModules: diff.removedModules,
            addedDependencies: diff.addedDependencies.map(edge), removedDependencies: diff.removedDependencies.map(edge),
            changedDependencies: diff.changedDependencies.map { Output.Change(from: $0.new.from, to: $0.new.to, old: edge($0.old), new: edge($0.new)) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try! encoder.encode(output), as: UTF8.self) + "\n"
    }
}
