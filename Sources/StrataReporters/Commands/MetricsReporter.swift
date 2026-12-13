import Foundation
import StrataCore

/// `strata metrics` (FR-15, FR-16, FR-17): per-module coupling metrics, the critical path,
/// cycles, and hubs.
public struct MetricsReporter: Sendable {
    public enum Format: String, CaseIterable, Sendable {
        case text, json, csv
    }

    public enum SortKey: String, CaseIterable, Sendable {
        case name
        case fanIn = "fan-in"
        case fanOut = "fan-out"
        case instability, depth, transitive, impact
    }

    public init() {}

    /// What the command reports, computed once for every format.
    public struct Summary: Sendable, Encodable {
        public var modules: [ModuleMetrics]
        public var longestChain: [[String]]
        public var cycles: [[String]]
        /// Modules in the top 10% for both fan-in and fan-out.
        public var hubs: [String]
    }

    /// - Parameter graph: the measured graph: first-party modules and their external
    ///   dependencies, without system frameworks and tests (as for `limits`).
    public func summarize(_ graph: ModuleGraph, sort: SortKey) -> Summary {
        let firstParty = Set(graph.modules.filter(\.isFirstParty).map(\.name))
        let all = graph.metrics().filter { firstParty.contains($0.module) }
        let modules = all.sorted { a, b in
            let (x, y): (Double, Double)
            switch sort {
            case .name: return a.module < b.module
            case .fanIn: (x, y) = (Double(a.fanIn), Double(b.fanIn))
            case .fanOut: (x, y) = (Double(a.fanOut), Double(b.fanOut))
            case .instability: (x, y) = (a.instability ?? -1, b.instability ?? -1)
            case .depth: (x, y) = (Double(a.depth), Double(b.depth))
            case .transitive: (x, y) = (Double(a.transitiveDependencyCount), Double(b.transitiveDependencyCount))
            case .impact: (x, y) = (Double(a.rebuildImpact), Double(b.rebuildImpact))
            }
            return x != y ? x > y : a.module < b.module  // biggest first
        }
        return Summary(
            modules: modules,
            longestChain: graph.subgraph(modules: { firstParty.contains($0.name) }).longestChain(),
            cycles: graph.cycles().map(\.path),
            hubs: Self.hubs(all)
        )
    }

    /// God-module detection by percentile (FR-15): a hub is used directly by many modules
    /// (fan-in) and itself uses many directly (fan-out), in the top 10% for each, and at
    /// least 2 of each. Either alone is normal: a utility is used everywhere; an app uses
    /// everything. Both together is a module that everything goes through, and that
    /// changes for many reasons.
    ///
    /// (Not transitive counts: everything that depends on a module has more transitive
    /// dependencies than it does, so nothing could ever top both lists.)
    static func hubs(_ metrics: [ModuleMetrics]) -> [String] {
        guard metrics.count >= 2 else { return [] }
        let fanIn = max(percentile90(metrics.map(\.fanIn)), 2)
        let fanOut = max(percentile90(metrics.map(\.fanOut)), 2)
        return metrics.filter { $0.fanIn >= fanIn && $0.fanOut >= fanOut }.map(\.module).sorted()
    }

    /// Nearest-rank 90th percentile.
    static func percentile90(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let rank = Int((0.9 * Double(sorted.count)).rounded(.up))
        return sorted[max(0, min(sorted.count - 1, rank - 1))]
    }

    public func render(_ summary: Summary, format: Format) -> String {
        switch format {
        case .text: renderText(summary)
        case .json: renderJSON(summary)
        case .csv: renderCSV(summary)
        }
    }

    static let columns = ["Module", "Fan-in", "Fan-out", "Instability", "Depth", "Transitive", "Rebuild impact"]

    func row(_ m: ModuleMetrics) -> [String] {
        [m.module, "\(m.fanIn)", "\(m.fanOut)", m.instability.map { String(format: "%.2f", $0) } ?? "–", "\(m.depth)",
         "\(m.transitiveDependencyCount)", "\(m.rebuildImpact)"]
    }

    func renderText(_ summary: Summary) -> String {
        let rows = [Self.columns] + summary.modules.map(row)
        let widths = Self.columns.indices.map { column in rows.map { $0[column].count }.max()! }
        var lines = rows.map { cells in
            cells.enumerated().map { index, cell in
                let padding = String(repeating: " ", count: widths[index] - cell.count)
                return index == 0 ? cell + padding : padding + cell  // names left, numbers right
            }.joined(separator: "  ")
        }
        lines.insert(widths.map { String(repeating: "─", count: $0) }.joined(separator: "  "), at: 1)

        lines.append("")
        let chain = summary.longestChain.map { $0.count == 1 ? $0[0] : "{" + $0.joined(separator: ", ") + "}" }
        lines.append("Longest dependency chain (\(chain.count) step\(chain.count == 1 ? "" : "s")): " + chain.joined(separator: " → "))
        lines.append(summary.cycles.isEmpty ? "Cycles: none" : "Cycles: " + summary.cycles.map { $0.joined(separator: " → ") }.joined(separator: "; "))
        lines.append(summary.hubs.isEmpty
            ? "Hubs: none"
            : "Hubs (top 10% for both fan-in and fan-out): " + summary.hubs.joined(separator: ", "))
        return lines.joined(separator: "\n") + "\n"
    }

    func renderJSON(_ summary: Summary) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try! encoder.encode(summary), as: UTF8.self) + "\n"
    }

    func renderCSV(_ summary: Summary) -> String {
        let header = ["module", "fan_in", "fan_out", "instability", "depth", "transitive_dependencies", "rebuild_impact"]
        let rows = summary.modules.map { m in
            [csvField(m.module), "\(m.fanIn)", "\(m.fanOut)", m.instability.map { String(format: "%.4f", $0) } ?? "",
             "\(m.depth)", "\(m.transitiveDependencyCount)", "\(m.rebuildImpact)"].joined(separator: ",")
        }
        return ([header.joined(separator: ",")] + rows).joined(separator: "\n") + "\n"
    }

    func csvField(_ text: String) -> String {
        text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }
}
