/// The result of `ModuleGraph.paths(from:to:limit:)`.
public struct PathSearchResult: Hashable, Sendable, Codable {
    /// Each path lists modules from source to target. Shortest first, then alphabetical.
    public let paths: [[String]]
    /// True when more paths exist than the limit allowed.
    public let isTruncated: Bool

    public init(paths: [[String]], isTruncated: Bool) {
        self.paths = paths
        self.isTruncated = isTruncated
    }
}

extension ModuleGraph {
    /// Every simple path from `source` to `target` (FR-18: "why does A pull in B?").
    ///
    /// Graphs with many diamonds have exponentially many paths, so the search stops after
    /// `limit` paths and sets `isTruncated`. A module never has a path to itself.
    public func paths(from source: String, to target: String, limit: Int = 100) -> PathSearchResult {
        let graph = IndexedGraph(self)
        guard let start = graph.indexOf[source], let end = graph.indexOf[target], start != end, limit > 0 else {
            return PathSearchResult(paths: [], isTruncated: false)
        }

        // Pruning: walking backwards from the target marks every module that can still
        // reach it. The search never steps onto any other module, so it never wastes time
        // in parts of the graph that lead nowhere.
        let canReachTarget = graph.reach(from: end, along: graph.predecessors)
        guard canReachTarget[start] else {
            return PathSearchResult(paths: [], isTruncated: false)
        }

        var found: [[Int]] = []
        var isTruncated = false
        var path = [start]
        var onPath = Array(repeating: false, count: graph.count)
        onPath[start] = true

        func extend(from node: Int) {
            for next in graph.successors[node] where canReachTarget[next] && !onPath[next] {
                if next == end {
                    guard found.count < limit else {
                        isTruncated = true
                        return
                    }
                    found.append(path + [end])
                    continue
                }
                path.append(next)
                onPath[next] = true
                extend(from: next)
                path.removeLast()
                onPath[next] = false
                if isTruncated { return }
            }
        }
        extend(from: start)

        // Indices follow name order, so comparing index arrays sorts paths alphabetically.
        let sorted = found.sorted { $0.count != $1.count ? $0.count < $1.count : $0.lexicographicallyPrecedes($1) }
        return PathSearchResult(paths: sorted.map { $0.map { graph.names[$0] } }, isTruncated: isTruncated)
    }

    /// One shortest path from `source` to `target`, or nil when `source` doesn't depend on `target`.
    public func shortestPath(from source: String, to target: String) -> [String]? {
        let graph = IndexedGraph(self)
        guard let start = graph.indexOf[source], let end = graph.indexOf[target], start != end else { return nil }

        var parent = Array<Int?>(repeating: nil, count: graph.count)
        var seen = Array(repeating: false, count: graph.count)
        seen[start] = true
        var queue = [start]
        var head = 0
        while head < queue.count {
            let node = queue[head]
            head += 1
            for next in graph.successors[node] where !seen[next] {
                seen[next] = true
                parent[next] = node
                if next == end {
                    var path = [end]
                    while let previous = parent[path.last!] {
                        path.append(previous)
                    }
                    return path.reversed().map { graph.names[$0] }
                }
                queue.append(next)
            }
        }
        return nil
    }
}
