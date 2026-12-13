import Foundation
import StrataCore
import StrataImports
import StrataSPM
import StrataXcode

/// Reads a whole repository into one graph: Swift packages (step 2), Xcode projects
/// (step 8) and the imports in their sources (step 3).
///
/// The extractors don't know about each other. This is where their results meet: an
/// Xcode target that uses a product of a local package gets edges to that product's
/// modules, which only the SPM extractor knows.
public struct ProjectExtractor: Sendable {
    /// Paths relative to the root that are skipped entirely.
    public var excludedPaths: [String]

    public init(excludedPaths: [String] = []) {
        self.excludedPaths = excludedPaths
    }

    public func extract(root: URL) async throws -> ExtractionResult {
        let root = root.canonical
        let packages = try await SPMExtractor(excludedPaths: excludedPaths, warnsWhenEmpty: false).extract(root: root)
        let projects = XcodeExtractor(excludedPaths: excludedPaths).extract(root: root)

        var result = Self.merge(packages, projects)
        // Only when nothing else has been said: an unreadable project, or Xcode projects
        // skipped on Linux, already explain an empty graph.
        if !result.graph.modules.contains(where: \.isFirstParty) && result.diagnostics.isEmpty {
            result.diagnostics.append(Diagnostic(.warning, "No Swift package or Xcode project found under \(root.path)."))
        }
        ImportScanner().addImports(to: &result, root: root)
        return result
    }

    /// Adds the Xcode result to the SPM result, then resolves Xcode's dependencies on
    /// local package products.
    static func merge(_ packages: ExtractionResult, _ projects: ExtractionResult) -> ExtractionResult {
        var result = packages
        result.diagnostics += projects.diagnostics

        // A module built both by a package and by an Xcode target (projects generated from
        // packages do this): the package's definition wins, so edges aren't mixed up.
        let duplicates = Set(projects.graph.modules.filter { $0.isFirstParty && packages.graph[$0.name]?.isFirstParty == true }.map(\.name))
        for name in duplicates.sorted() {
            result.diagnostics.append(Diagnostic(
                .warning, "Module '\(name)' is defined by a Swift package and by an Xcode target; using the package.",
                file: projects.manifests[name]
            ))
        }
        for module in projects.graph.modules where !duplicates.contains(module.name) {
            result.graph.add(module)
        }
        for dependency in projects.graph.dependencies where !duplicates.contains(dependency.from) {
            result.graph.add(dependency)
        }
        result.sources += projects.sources.filter { !duplicates.contains($0.module) }
        result.sources.sort { ($0.module, $0.directory) < ($1.module, $1.directory) }
        result.manifests.merge(projects.manifests.filter { !duplicates.contains($0.key) }) { package, _ in package }

        for dependency in projects.productDependencies where !duplicates.contains(dependency.from) {
            // Prefer the packages the project references; fall back to any local package.
            let candidates = packages.products.filter { $0.name == dependency.product }
            let product = candidates.first { dependency.packages.contains($0.package) } ?? candidates.first
            if let product {
                for module in product.modules {
                    result.graph.addDeclaredDependency(from: dependency.from, to: module, product: "\(product.packageName)/\(product.name)")
                }
            } else {
                // A local package outside the root: like a remote one, all we know is the product's name.
                result.graph.add(Module(name: dependency.product, kind: .library, origin: .externalPackage))
                result.graph.addDeclaredDependency(from: dependency.from, to: dependency.product)
            }
        }
        return result
    }
}
