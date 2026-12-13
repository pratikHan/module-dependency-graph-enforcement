import StrataCore
import Testing

@Suite struct ModuleGraphTests {
    @Test func declaredAndImportedEvidenceMergeIntoOneEdge() {
        var graph = ModuleGraph()
        graph.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "B.swift", line: 3))
        graph.addDeclaredDependency(from: "Feature", to: "Networking")
        graph.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "A.swift", line: 1))
        graph.addImport(from: "Feature", to: "Networking", at: SourceLocation(file: "B.swift", line: 3))

        #expect(graph.dependencies.count == 1)
        let edge = graph.dependency(from: "Feature", to: "Networking")
        #expect(edge?.isDeclared == true)
        #expect(edge?.importLocations.map(\.description) == ["A.swift:1", "B.swift:3"])
        #expect(edge?.isImplicit == false)
        #expect(edge?.isUnused == false)
    }

    @Test func implicitAndUnusedEdges() {
        var graph = ModuleGraph()
        graph.addImport(from: "Feature", to: "Persistence", at: SourceLocation(file: "F.swift", line: 2))
        graph.addDeclaredDependency(from: "Feature", to: "Analytics")

        #expect(graph.dependency(from: "Feature", to: "Persistence")?.isImplicit == true)
        #expect(graph.dependency(from: "Feature", to: "Analytics")?.isUnused == true)
    }

    @Test func oneReexportingImportMarksTheWholeEdge() {
        var graph = ModuleGraph()
        graph.addDeclaredDependency(from: "Umbrella", to: "Domain")
        graph.addImport(from: "Umbrella", to: "Domain", at: SourceLocation(file: "A.swift", line: 1), isReexported: true)
        graph.addImport(from: "Umbrella", to: "Domain", at: SourceLocation(file: "B.swift", line: 1))
        #expect(graph.dependency(from: "Umbrella", to: "Domain")?.isReexported == true)
    }

    @Test func edgesCreatePlaceholderModulesThatLaterGetFilledIn() {
        var graph = ModuleGraph()
        graph.addDeclaredDependency(from: "Feature", to: "UIKit")
        #expect(graph["UIKit"]?.origin == .unknown)

        graph.add(Module(name: "UIKit", origin: .system, tags: ["sdk"]))
        graph.add(Module(name: "UIKit", tags: ["ui"]))  // knows less, must not erase origin

        #expect(graph["UIKit"] == Module(name: "UIKit", origin: .system, tags: ["sdk", "ui"]))
    }

    @Test func selfEdgesAreIgnored() {
        var graph = ModuleGraph()
        graph.addDeclaredDependency(from: "A", to: "A")
        #expect(graph.dependencies.isEmpty)
    }

    @Test func accessorsAreSorted() {
        let graph = graph("C -> B", "C -> A", "A -> B", "D -> B")
        #expect(graph.moduleNames == ["A", "B", "C", "D"])
        #expect(graph.dependencies(of: "C").map(\.to) == ["A", "B"])
        #expect(graph.dependents(of: "B") == ["A", "C", "D"])
        #expect(graph.dependencies.map { "\($0.from)->\($0.to)" } == ["A->B", "C->A", "C->B", "D->B"])
    }

    @Test func subgraphKeepsOnlyMatchingModulesAndEdgesBetweenThem() {
        var graph = graph("App -> Feature", "Feature -> Alamofire")
        graph.add(Module(name: "App", origin: .firstParty))
        graph.add(Module(name: "Feature", origin: .firstParty))
        graph.add(Module(name: "Alamofire", origin: .externalPackage))
        graph.addImport(from: "Feature", to: "Domain", at: SourceLocation(file: "F.swift", line: 1))
        graph.add(Module(name: "Domain", origin: .firstParty))

        let firstParty = graph.subgraph(modules: \.isFirstParty)
        #expect(firstParty.moduleNames == ["App", "Domain", "Feature"])
        #expect(firstParty.dependencies.count == 2)

        let declaredOnly = firstParty.subgraph(dependencies: \.isDeclared)
        #expect(declaredOnly.dependencies.map(\.to) == ["Feature"])
    }
}
