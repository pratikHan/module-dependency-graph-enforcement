import Foundation
import StrataCore

/// Builds a graph from declared edges written as "A -> B".
func graph(_ edges: String...) -> ModuleGraph {
    var graph = ModuleGraph()
    for edge in edges {
        let parts = edge.split(separator: "->").map { $0.trimmingCharacters(in: .whitespaces) }
        graph.addDeclaredDependency(from: parts[0], to: parts[1])
    }
    return graph
}

/// The layered example used in the learning notes:
///
///     App → SearchFeature → SearchInterface → Domain
///     App → ProfileFeature → DesignSystem
///     SearchFeature → DesignSystem
let layeredGraph = graph(
    "App -> SearchFeature",
    "App -> ProfileFeature",
    "SearchFeature -> SearchInterface",
    "SearchFeature -> DesignSystem",
    "ProfileFeature -> DesignSystem",
    "SearchInterface -> Domain"
)
