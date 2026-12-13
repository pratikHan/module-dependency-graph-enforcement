import Foundation
import StrataCore

/// A package directory together with its decoded manifest.
struct LoadedPackage: Sendable {
    /// Canonical absolute path of the directory containing `Package.swift`.
    var directory: URL
    var manifest: PackageManifest
}

/// Turns loaded manifests into a `ModuleGraph`.
///
/// Kept separate from process running and file discovery so it can be tested with
/// hand-written manifests.
enum SPMGraphBuilder {
    static func build(packages: [LoadedPackage], root: URL) -> ExtractionResult {
        let root = root.canonical
        let packages = packages.sorted { $0.directory.path < $1.directory.path }
        let packagesByPath = Dictionary(packages.map { ($0.directory.canonical.path, $0) }, uniquingKeysWith: { first, _ in first })
        var result = ExtractionResult()
        var packageOfModule: [String: String] = [:]

        for package in packages {
            let packagePath = package.directory.relativePath(from: root)
            let manifestPath = packagePath.isEmpty ? "Package.swift" : packagePath + "/Package.swift"
            let resolver = DependencyResolver(package: package, packagesByPath: packagesByPath)
            for product in package.manifest.products.sorted(by: { $0.name < $1.name }) {
                result.products.append(PackageProduct(
                    package: packagePath, packageName: package.manifest.name, name: product.name, modules: product.targets
                ))
            }

            for target in package.manifest.targets.sorted(by: { $0.name < $1.name }) {
                // Module names must be unique within a build. Two unrelated packages can
                // still reuse a name; keep the first so their edges don't get mixed up.
                if let owner = packageOfModule[target.name] {
                    result.diagnostics.append(Diagnostic(
                        .warning,
                        "Module '\(target.name)' is also defined in '\(owner.isEmpty ? "." : owner)'; ignoring this one.",
                        file: manifestPath
                    ))
                    continue
                }
                packageOfModule[target.name] = packagePath
                result.manifests[target.name] = manifestPath

                let directory = sourceDirectory(of: target, in: package.directory).relativePath(from: root)
                result.graph.add(module(for: target, packageName: package.manifest.name, path: directory))

                if [.regular, .executable, .test, .macro].contains(target.kind) {
                    result.sources.append(SourceLayout(
                        module: target.name,
                        directory: directory,
                        excludedPaths: target.exclude.sorted(),
                        sourcePaths: target.sources?.sorted()
                    ))
                }

                for dependency in target.dependencies {
                    let resolved = resolver.resolve(dependency)
                    for dependencyModule in resolved.modules {
                        result.graph.add(dependencyModule)
                        result.graph.addDeclaredDependency(from: target.name, to: dependencyModule.name, product: resolved.product)
                    }
                }
            }
        }

        result.sources.sort { $0.module < $1.module }
        return result
    }

    static func module(for target: PackageManifest.Target, packageName: String, path: String) -> Module {
        let kind: Module.Kind
        switch target.kind {
        case .regular, .binary, .system: kind = .library
        case .executable: kind = .executable
        case .test: kind = .test
        case .macro: kind = .macro
        case .plugin: kind = .plugin
        }
        let origin: Module.Origin
        switch target.kind {
        case .binary: origin = .externalPackage  // prebuilt: the code isn't in the repo
        case .system: origin = .system  // wraps a system C library
        default: origin = .firstParty
        }
        return Module(name: target.name, kind: kind, origin: origin, path: path, tags: ["package:\(packageName)"])
    }

    /// The target's directory: its explicit `path:`, or where SwiftPM looks by default.
    ///
    /// SwiftPM's default is `<predefined directory>/<target name>`, where the predefined
    /// directory is the first of these that exists.
    static func sourceDirectory(of target: PackageManifest.Target, in packageDirectory: URL) -> URL {
        if let path = target.path {
            return packageDirectory.appendingPathComponent(path)
        }
        let candidates: [String]
        switch target.kind {
        case .test: candidates = ["Tests", "Sources", "Source", "src", "srcs"]
        case .plugin: candidates = ["Plugins"]
        default: candidates = ["Sources", "Source", "src", "srcs"]
        }
        for candidate in candidates {
            let directory = packageDirectory.appendingPathComponent(candidate).appendingPathComponent(target.name)
            if FileManager.default.fileExists(atPath: directory.path) {
                return directory
            }
        }
        return packageDirectory.appendingPathComponent(candidates[0]).appendingPathComponent(target.name)
    }
}

/// Works out which modules one target dependency refers to.
struct DependencyResolver {
    let package: LoadedPackage
    let packagesByPath: [String: LoadedPackage]

    /// - A target in the same package → that target's module.
    /// - A product of a local package we loaded → the modules of the product's targets,
    ///   because `import` names modules, not products.
    /// - Anything else (remote packages, local packages outside the scanned directory) →
    ///   one external module named after the product. Without resolving the package we
    ///   can't see its targets, and product names usually match module names.
    ///
    /// For products of local packages, also returns the product as "Package/Product", so
    /// the rules can treat a multi-module product as one dependency.
    func resolve(_ dependency: PackageManifest.TargetDependency) -> (modules: [Module], product: String?) {
        switch dependency {
        case .target(let name):
            return ([Module(name: name)], nil)

        case .byName(let name):
            if package.manifest.targets.contains(where: { $0.name == name }) {
                return ([Module(name: name)], nil)
            }
            for dependency in package.manifest.dependencies {
                if let local = localPackage(for: dependency),
                   let product = local.manifest.products.first(where: { $0.name == name })
                {
                    return (product.targets.map { Module(name: $0) }, "\(local.manifest.name)/\(product.name)")
                }
            }
            // SwiftPM only allows by-name product references when the package is named
            // like the product, e.g. "Alamofire".
            let identity = package.manifest.dependencies.first { $0.identity == name.lowercased() }?.identity
            return ([externalModule(named: name, package: identity)], nil)

        case .product(let name, let packageName):
            let packageName = packageName ?? name
            let dependency = package.manifest.dependencies.first { matches($0, packageName) }
            if let dependency, let local = localPackage(for: dependency),
               let product = local.manifest.products.first(where: { $0.name == name })
            {
                return (product.targets.map { Module(name: $0) }, "\(local.manifest.name)/\(product.name)")
            }
            return ([externalModule(named: name, package: packageName)], nil)
        }
    }

    private func localPackage(for dependency: PackageManifest.PackageDependency) -> LoadedPackage? {
        guard case .fileSystem(let path) = dependency.location else { return nil }
        return packagesByPath[URL(fileURLWithPath: path).canonical.path]
    }

    /// `.product(package:)` names a dependency by identity (directory or repo name), or,
    /// in older manifests, by the dependency's declared package name.
    private func matches(_ dependency: PackageManifest.PackageDependency, _ packageName: String) -> Bool {
        dependency.identity == packageName.lowercased() || localPackage(for: dependency)?.manifest.name == packageName
    }

    private func externalModule(named name: String, package: String?) -> Module {
        Module(name: name, kind: .library, origin: .externalPackage, tags: package.map { ["package:\($0)"] } ?? [])
    }
}
