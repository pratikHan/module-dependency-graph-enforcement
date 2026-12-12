/// An integer-indexed snapshot of a `ModuleGraph` that the algorithms run on.
///
/// Modules are numbered in name order and every adjacency list is sorted, so each
/// traversal visits nodes in the same order and results are deterministic (NFR-5).
/// Arrays indexed by `Int` are also much faster than dictionaries keyed by `String`.
struct IndexedGraph {
    let names: [String]
    let indexOf: [String: Int]
    /// `successors[v]`: modules that `v` depends on.
    let successors: [[Int]]
    /// `predecessors[v]`: modules that depend on `v`.
    let predecessors: [[Int]]

    var count: Int { names.count }

    init(_ graph: ModuleGraph) {
        let names = graph.moduleNames
        var indexOf: [String: Int] = [:]
        for (index, name) in names.enumerated() {
            indexOf[name] = index
        }
        var successors = Array(repeating: [Int](), count: names.count)
        var predecessors = Array(repeating: [Int](), count: names.count)
        // `graph.dependencies` is sorted by (from, to), so both lists come out sorted.
        for dependency in graph.dependencies {
            let from = indexOf[dependency.from]!
            let to = indexOf[dependency.to]!
            successors[from].append(to)
            predecessors[to].append(from)
        }
        self.names = names
        self.indexOf = indexOf
        self.successors = successors
        self.predecessors = predecessors
    }

    /// Breadth-first search. `result[v]` is true when `v` is reachable from `start`
    /// along `adjacency`; `start` itself is always marked.
    func reach(from start: Int, along adjacency: [[Int]]) -> [Bool] {
        var seen = Array(repeating: false, count: count)
        seen[start] = true
        var queue = [start]
        var head = 0
        while head < queue.count {
            let node = queue[head]
            head += 1
            for next in adjacency[node] where !seen[next] {
                seen[next] = true
                queue.append(next)
            }
        }
        return seen
    }

    /// Nodes reachable from `start` along `adjacency`, excluding `start`, in index order.
    func reachable(from start: Int, along adjacency: [[Int]]) -> [Int] {
        let seen = reach(from: start, along: adjacency)
        return seen.indices.filter { $0 != start && seen[$0] }
    }
}
