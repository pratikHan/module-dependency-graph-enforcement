import StrataCore
import Testing

@Suite struct NeighborhoodTests {
    // App → SearchFeature → SearchInterface → Domain;  App → ProfileFeature → DesignSystem;  SearchFeature → DesignSystem
    @Test func depthCountsStepsInBothDirections() {
        #expect(layeredGraph.neighborhood(of: "SearchFeature", depth: 0).moduleNames == ["SearchFeature"])
        #expect(layeredGraph.neighborhood(of: "SearchFeature", depth: 1).moduleNames == ["App", "DesignSystem", "SearchFeature", "SearchInterface"])
        #expect(layeredGraph.neighborhood(of: "SearchFeature", depth: 2).moduleNames == ["App", "DesignSystem", "Domain", "SearchFeature", "SearchInterface"])
    }

    @Test func keepsOnlyEdgesBetweenIncludedModules() {
        let view = layeredGraph.neighborhood(of: "SearchInterface", depth: 1)
        #expect(view.dependencies.map { "\($0.from)->\($0.to)" } == ["SearchFeature->SearchInterface", "SearchInterface->Domain"])
    }

    @Test func unknownModuleGivesAnEmptyGraph() {
        #expect(layeredGraph.neighborhood(of: "Nope", depth: 3).isEmpty)
    }
}

@Suite struct GraphDiffTests {
    @Test func addedRemovedAndChanged() {
        var old = graph("App -> Feature", "Feature -> Legacy")
        old.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "F.swift", line: 1))

        var new = graph("App -> Feature", "Feature -> Analytics")
        new.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "F.swift", line: 9))  // moved: not a change
        new.addDeclaredDependency(from: "Feature", to: "Networking")                                     // now declared: a change

        let diff = GraphDiff(from: old, to: new)
        #expect(diff.addedModules == ["Analytics"])
        #expect(diff.removedModules == ["Legacy"])
        #expect(diff.addedDependencies.map(\.to) == ["Analytics"])
        #expect(diff.removedDependencies.map(\.to) == ["Legacy"])
        #expect(diff.changedDependencies.map(\.new.to) == ["Networking"])
        #expect(diff.changedDependencies.first?.old.isDeclared == false)
        #expect(!diff.isEmpty)
    }

    @Test func movingAnImportIsNotAChange() {
        var old = ModuleGraph(), new = ModuleGraph()
        old.addImport(from: "A", to: "B", at: SourceLocation(file: "A.swift", line: 1))
        new.addImport(from: "A", to: "B", at: SourceLocation(file: "Moved.swift", line: 40))
        #expect(GraphDiff(from: old, to: new).isEmpty)
    }
}
