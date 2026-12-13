import StrataCore

/// Positions for drawing a dependency graph top-down: a simplified Sugiyama layout.
///
/// 1. **Rows.** A module's row comes from its depth (step 1): modules nothing depends on
///    sit at the top, leaves at the bottom, so every arrow points downward. Modules in a
///    cycle share a depth, and so a row.
/// 2. **Dummy nodes.** An edge that skips rows gets an invisible waypoint in every row it
///    crosses. Waypoints are ordered like modules, so long edges get their own lane
///    instead of running through the boxes in between.
/// 3. **Order within rows.** Start alphabetically, then repeatedly move each item toward
///    the average position of its neighbors in other rows (the "barycenter" heuristic).
///    That pulls connected modules together and removes most crossings.
/// 4. **Coordinates.** Rows are spaced evenly; within a row, items are placed side by side
///    with their widths, and each row is centered.
///
/// Deterministic: the same graph always gets the same picture.
public struct GraphLayout: Sendable {
    public struct Node: Sendable, Equatable {
        public var x: Double  // center
        public var y: Double  // center
        public var width: Double
        public var row: Int
    }

    public struct Point: Sendable, Equatable, Encodable {
        public var x: Double
        public var y: Double
    }

    public var nodes: [String: Node]
    /// Waypoints of edges that skip rows, keyed by "from→to". Edges between adjacent rows
    /// (or within a row) have none.
    public var waypoints: [String: [Point]]
    public var width: Double
    public var height: Double

    public static let nodeHeight = 36.0
    static let rowGap = 90.0
    static let columnGap = 28.0
    static let margin = 40.0
    static let dummyWidth = 14.0

    /// Rough text width for a 13 px system font: enough to size boxes without a renderer.
    static func width(of label: String) -> Double {
        max(80, Double(label.count) * 7.6 + 28)
    }

    public static func key(from: String, to: String) -> String { "\(from)→\(to)" }

    /// An item in a row: a module, or a waypoint of a long edge.
    private enum Item: Hashable, Comparable {
        case module(String)
        case waypoint(from: String, to: String, row: Int)

        var sortName: String {
            switch self {
            case .module(let name): name
            case .waypoint(let from, let to, _): from + "→" + to
            }
        }

        static func < (a: Item, b: Item) -> Bool { a.sortName < b.sortName }
    }

    public init(_ graph: ModuleGraph, sweeps: Int = 8) {
        let names = graph.moduleNames
        guard !names.isEmpty else {
            nodes = [:]
            waypoints = [:]
            width = 0
            height = 0
            return
        }
        let metrics = Dictionary(uniqueKeysWithValues: graph.metrics().map { ($0.module, $0) })
        let maxDepth = metrics.values.map(\.depth).max() ?? 0
        let rowOf = Dictionary(uniqueKeysWithValues: names.map { ($0, maxDepth - (metrics[$0]?.depth ?? 0)) })

        var rows = Array(repeating: [Item](), count: maxDepth + 1)
        var itemRow: [Item: Int] = [:]
        var neighbors: [Item: [Item]] = [:]
        func connect(_ a: Item, _ b: Item) {
            neighbors[a, default: []].append(b)
            neighbors[b, default: []].append(a)
        }
        for name in names {
            rows[rowOf[name]!].append(.module(name))
            itemRow[.module(name)] = rowOf[name]!
        }
        for dependency in graph.dependencies {
            let (top, bottom) = (rowOf[dependency.from]!, rowOf[dependency.to]!)
            var previous = Item.module(dependency.from)
            if bottom > top + 1 {
                for row in (top + 1)..<bottom {
                    let waypoint = Item.waypoint(from: dependency.from, to: dependency.to, row: row)
                    rows[row].append(waypoint)
                    itemRow[waypoint] = row
                    connect(previous, waypoint)
                    previous = waypoint
                }
            }
            connect(previous, .module(dependency.to))
        }
        for r in rows.indices {
            rows[r].sort()
        }

        var position: [Item: Double] = [:]
        func place() {
            position = [:]
            for row in rows {
                for (index, item) in row.enumerated() {
                    // Normalized to 0…1 so rows of different sizes are comparable.
                    position[item] = row.count == 1 ? 0.5 : Double(index) / Double(row.count - 1)
                }
            }
        }
        place()
        for sweep in 0..<sweeps {
            // Alternate top-down and bottom-up, as Sugiyama does.
            let order = sweep.isMultiple(of: 2) ? Array(rows.indices) : rows.indices.reversed()
            for r in order {
                let barycenter = { (item: Item) -> Double in
                    let others = (neighbors[item] ?? []).filter { itemRow[$0] != r }.compactMap { position[$0] }
                    return others.isEmpty ? position[item]! : others.reduce(0, +) / Double(others.count)
                }
                let keys = Dictionary(uniqueKeysWithValues: rows[r].map { ($0, barycenter($0)) })
                rows[r].sort { keys[$0]! != keys[$1]! ? keys[$0]! < keys[$1]! : $0 < $1 }
                place()
            }
        }

        // Coordinates: each row laid out left to right, then centered on the widest row.
        func itemWidth(_ item: Item) -> Double {
            if case .module(let name) = item { return Self.width(of: name) }
            return Self.dummyWidth
        }
        let rowWidths = rows.map { row in
            row.map(itemWidth).reduce(0, +) + Double(max(0, row.count - 1)) * Self.columnGap
        }
        let widest = rowWidths.max() ?? 0
        var nodes: [String: Node] = [:]
        var points: [Item: Point] = [:]
        for (r, row) in rows.enumerated() {
            var x = Self.margin + (widest - rowWidths[r]) / 2
            let y = Self.margin + Double(r) * (Self.nodeHeight + Self.rowGap) + Self.nodeHeight / 2
            for item in row {
                let w = itemWidth(item)
                if case .module(let name) = item {
                    nodes[name] = Node(x: x + w / 2, y: y, width: w, row: r)
                }
                points[item] = Point(x: x + w / 2, y: y)
                x += w + Self.columnGap
            }
        }
        var waypoints: [String: [Point]] = [:]
        for dependency in graph.dependencies where rowOf[dependency.to]! > rowOf[dependency.from]! + 1 {
            waypoints[Self.key(from: dependency.from, to: dependency.to)] = ((rowOf[dependency.from]! + 1)..<rowOf[dependency.to]!).map {
                points[.waypoint(from: dependency.from, to: dependency.to, row: $0)]!
            }
        }
        self.nodes = nodes
        self.waypoints = waypoints
        self.width = widest + 2 * Self.margin
        self.height = 2 * Self.margin + Double(rows.count) * Self.nodeHeight + Double(rows.count - 1) * Self.rowGap
    }
}
