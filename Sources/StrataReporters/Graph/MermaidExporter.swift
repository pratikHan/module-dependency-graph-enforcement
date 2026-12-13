import StrataCore

/// Mermaid flowchart (FR-21). GitHub renders Mermaid in Markdown, so this can go straight
/// into a README, an issue or a pull-request comment inside a ```mermaid block.
///
/// Mermaid has no dashed-vs-dotted arrow distinction, so every edge is `-->` and its
/// style (dash pattern, color, width) is set with `linkStyle`, by edge number.
public struct MermaidExporter: Sendable {
    public init() {}

    public func render(_ document: GraphDocument) -> String {
        let graph = document.graph
        // Mermaid ids must be simple; module names may not be. m0, m1, … in name order.
        let ids = Dictionary(uniqueKeysWithValues: graph.moduleNames.enumerated().map { ($1, "m\($0)") })
        let cycleModules = document.modulesInCycles
        var lines = ["flowchart TD"]

        func node(_ module: Module) -> String {
            var text = "\(ids[module.name]!)[\"\(escape(module.name))\"]"
            if !module.isFirstParty { text += ":::external" } else if cycleModules.contains(module.name) { text += ":::cycle" }
            return text
        }

        for (index, layer) in document.layers.enumerated() {
            let members = graph.modules.filter { document.layerOfModule[$0.name] == index }
            guard !members.isEmpty else { continue }
            lines.append("    subgraph L\(index)[\"\(escape(layer))\"]")
            lines += members.map { "        " + node($0) }
            lines.append("    end")
            lines.append("    style L\(index) fill:\(GraphStyle.layerFill(index)),stroke:\(GraphStyle.layerBorder(index))")
        }
        lines += graph.modules.filter { document.layerOfModule[$0.name] == nil }.map { "    " + node($0) }

        var styles: [String] = []
        for (index, dependency) in graph.dependencies.enumerated() {
            lines.append("    \(ids[dependency.from]!) --> \(ids[dependency.to]!)")
            var style: [String] = []
            switch document.evidence(of: dependency) {
            case .importedOnly: style.append("stroke-dasharray:6 4")
            case .declaredOnly: style.append("stroke-dasharray:2 4")
            case .declaredAndImported: break
            }
            let verdict = document.verdict(of: dependency)
            if verdict != .fine {
                style += ["stroke:\(GraphStyle.color(verdict))", "stroke-width:2px"]
            }
            if !style.isEmpty {
                styles.append("    linkStyle \(index) \(style.joined(separator: ","))")
            }
        }
        lines += styles
        lines.append("    classDef external fill:\(GraphStyle.external),stroke:\(GraphStyle.nodeBorder),stroke-dasharray:4 3")
        lines.append("    classDef cycle stroke:\(GraphStyle.color(.cycle)),stroke-width:2px")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Mermaid labels are quoted; `"` must be written as an entity.
    func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "#quot;")
    }
}
