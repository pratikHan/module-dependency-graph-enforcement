/// A dependency cycle (FR-14).
public struct Cycle: Hashable, Sendable, Codable {
    /// Every module in the cycle's strongly connected component, sorted by name.
    /// When several cycles overlap, they share one component.
    public let modules: [String]
    /// One shortest concrete cycle through the component, starting and ending at its
    /// first module, e.g. `["Core", "Utilities", "Core"]`.
    public let path: [String]

    public init(modules: [String], path: [String]) {
        self.modules = modules
        self.path = path
    }
}

extension ModuleGraph {
    /// Groups of modules that can all reach each other (Tarjan's algorithm).
    /// Modules outside any cycle form a group of one. Sorted by first module name.
    public func stronglyConnectedComponents() -> [[String]] {
        let graph = IndexedGraph(self)
        return graph.stronglyConnectedComponents()
            .sorted { $0[0] < $1[0] }
            .map { $0.map { graph.names[$0] } }
    }

    /// Every dependency cycle, one per strongly connected component with more than one module.
    public func cycles() -> [Cycle] {
        let graph = IndexedGraph(self)
        return graph.stronglyConnectedComponents()
            .filter { $0.count > 1 }
            .sorted { $0[0] < $1[0] }
            .map { component in
                Cycle(
                    modules: component.map { graph.names[$0] },
                    path: graph.shortestCycle(through: component[0], within: Set(component)).map { graph.names[$0] }
                )
            }
    }
}

extension IndexedGraph {
    /// Tarjan's strongly connected components, written iteratively so very deep graphs
    /// can't overflow the call stack.
    ///
    /// Each component's members are sorted. Components come out in reverse topological
    /// order: a component is emitted only after every component it depends on.
    func stronglyConnectedComponents() -> [[Int]] {
        var nextIndex = 0
        var index = Array<Int?>(repeating: nil, count: count)  // discovery order
        var lowLink = Array(repeating: 0, count: count)  // smallest index reachable while on the stack
        var onStack = Array(repeating: false, count: count)
        var stack: [Int] = []
        var components: [[Int]] = []

        func discover(_ node: Int) {
            index[node] = nextIndex
            lowLink[node] = nextIndex
            nextIndex += 1
            stack.append(node)
            onStack[node] = true
        }

        for root in 0..<count where index[root] == nil {
            // Replaces recursion: each frame is a node and the position of the next successor to try.
            var callStack: [(node: Int, nextSuccessor: Int)] = [(root, 0)]
            discover(root)

            while let (node, position) = callStack.last {
                if position < successors[node].count {
                    callStack[callStack.count - 1].nextSuccessor += 1
                    let next = successors[node][position]
                    if let nextIndex = index[next] {
                        // Already visited. If it's still on the stack it belongs to the
                        // current component, so `node` can reach back to it.
                        if onStack[next] {
                            lowLink[node] = min(lowLink[node], nextIndex)
                        }
                    } else {
                        discover(next)
                        callStack.append((next, 0))
                    }
                    continue
                }

                // All successors done: "return" to the parent.
                callStack.removeLast()
                if let parent = callStack.last?.node {
                    lowLink[parent] = min(lowLink[parent], lowLink[node])
                }
                // `node` is the root of a component: pop its members off the stack.
                if lowLink[node] == index[node] {
                    var component: [Int] = []
                    while true {
                        let member = stack.removeLast()
                        onStack[member] = false
                        component.append(member)
                        if member == node { break }
                    }
                    components.append(component.sorted())
                }
            }
        }
        return components
    }

    /// The shortest cycle `start → … → start` using only nodes in `members` (breadth-first).
    func shortestCycle(through start: Int, within members: Set<Int>) -> [Int] {
        var parent: [Int: Int] = [:]
        var queue = [start]
        var head = 0
        while head < queue.count {
            let node = queue[head]
            head += 1
            for next in successors[node] where members.contains(next) {
                if next == start {
                    var reversedPath = [node]
                    while reversedPath.last != start {
                        reversedPath.append(parent[reversedPath.last!]!)
                    }
                    return reversedPath.reversed() + [start]
                }
                if parent[next] == nil {
                    parent[next] = node
                    queue.append(next)
                }
            }
        }
        preconditionFailure("\(start) is not part of a cycle within \(members)")
    }
}
