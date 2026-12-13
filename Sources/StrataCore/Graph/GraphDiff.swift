/// What changed between two versions of a module graph (FR-23).
public struct GraphDiff: Sendable, Equatable {
    public var addedModules: [String]
    public var removedModules: [String]
    public var addedDependencies: [Dependency]
    public var removedDependencies: [Dependency]
    /// Edges in both versions whose evidence changed, e.g. an import that is now declared.
    public var changedDependencies: [Change]

    public struct Change: Sendable, Equatable {
        public var old: Dependency
        public var new: Dependency

        public init(old: Dependency, new: Dependency) {
            self.old = old
            self.new = new
        }
    }

    public init(from old: ModuleGraph, to new: ModuleGraph) {
        let oldModules = Set(old.moduleNames), newModules = Set(new.moduleNames)
        addedModules = newModules.subtracting(oldModules).sorted()
        removedModules = oldModules.subtracting(newModules).sorted()

        addedDependencies = new.dependencies.filter { old.dependency(from: $0.from, to: $0.to) == nil }
        removedDependencies = old.dependencies.filter { new.dependency(from: $0.from, to: $0.to) == nil }
        // Only whether it's declared or imported counts: moving an import to another line isn't a change.
        changedDependencies = new.dependencies.compactMap { edge in
            guard let before = old.dependency(from: edge.from, to: edge.to),
                  before.isDeclared != edge.isDeclared || before.isImported != edge.isImported
            else { return nil }
            return Change(old: before, new: edge)
        }
    }

    public var isEmpty: Bool {
        addedModules.isEmpty && removedModules.isEmpty && addedDependencies.isEmpty
            && removedDependencies.isEmpty && changedDependencies.isEmpty
    }
}
