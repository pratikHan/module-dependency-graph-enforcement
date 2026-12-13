import StrataCore

/// Graphviz DOT (FR-21). Render with `dot -Tsvg graph.dot -o graph.svg`.
///
/// Layers become clusters (boxes around their modules). Line style shows how a dependency
/// is known; color shows what the rules say. Hover an edge in an SVG for its violations.
public struct DOTExporter: Sendable {
    public init() {}

    public func render(_ document: GraphDocument) -> String {
        let graph = document.graph
        var lines = [
            "digraph \(quote(document.title)) {",
            "  graph [rankdir=TB, fontname=\"Helvetica\", fontsize=12, label=\(quote(document.title)), labelloc=t, nodesep=0.35, ranksep=0.7];",
            "  node [shape=box, style=\"rounded,filled\", fontname=\"Helvetica\", fontsize=11, fillcolor=\"\(GraphStyle.node)\", color=\"\(GraphStyle.nodeBorder)\"];",
            "  edge [color=\"\(GraphStyle.color(.fine))\", arrowsize=0.7];",
        ]
        let cycleModules = document.modulesInCycles
        func node(_ module: Module) -> String {
            var attributes: [String] = []
            if !module.isFirstParty {
                attributes += ["style=\"rounded,filled,dashed\"", "fillcolor=\"\(GraphStyle.external)\""]
            }
            if cycleModules.contains(module.name) {
                attributes += ["color=\"\(GraphStyle.color(.cycle))\"", "penwidth=2"]
            }
            return quote(module.name) + (attributes.isEmpty ? "" : " [\(attributes.joined(separator: ", "))]") + ";"
        }

        for (index, layer) in document.layers.enumerated() {
            let members = graph.modules.filter { document.layerOfModule[$0.name] == index }
            guard !members.isEmpty else { continue }
            lines.append("")
            lines.append("  subgraph \(quote("cluster_\(index)_\(layer)")) {")
            lines.append("    label=\(quote(layer)); style=\"rounded,filled\"; fillcolor=\"\(GraphStyle.layerFill(index))\"; color=\"\(GraphStyle.layerBorder(index))\";")
            lines += members.map { "    " + node($0) }
            lines.append("  }")
        }
        let unlayered = graph.modules.filter { document.layerOfModule[$0.name] == nil }
        if !unlayered.isEmpty {
            lines.append("")
            lines += unlayered.map { "  " + node($0) }
        }

        lines.append("")
        for dependency in graph.dependencies {
            var attributes: [String] = []
            switch document.evidence(of: dependency) {
            case .importedOnly: attributes.append("style=dashed")
            case .declaredOnly: attributes.append("style=dotted")
            case .declaredAndImported: break
            }
            let verdict = document.verdict(of: dependency)
            if verdict != .fine {
                attributes += ["color=\"\(GraphStyle.color(verdict))\"", "penwidth=2"]
                let tooltip = document.violations(from: dependency.from, to: dependency.to).map { "\($0.ruleID): \($0.reason)" }
                attributes.append("tooltip=\(quote(tooltip.joined(separator: "\n")))")
            }
            lines.append("  \(quote(dependency.from)) -> \(quote(dependency.to))" + (attributes.isEmpty ? "" : " [\(attributes.joined(separator: ", "))]") + ";")
        }
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }

    /// A DOT string: quotes and backslashes escaped, newlines as `\n`.
    func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}
