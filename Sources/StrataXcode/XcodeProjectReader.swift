#if canImport(XcodeProj)
import Foundation
import StrataCore
import XcodeProj

/// Reads Xcode projects with XcodeProj, in two passes:
///
/// 1. Load every project and name every target's module, so that
/// 2. dependencies can be resolved across projects: a target in `App.xcodeproj` may depend
///    on a target in `Features.xcodeproj`, or link the framework it builds.
struct XcodeProjectReader {
    let root: URL

    /// One loaded `.xcodeproj`.
    struct Project {
        var url: URL
        /// The directory paths in the project are relative to (`SOURCE_ROOT`).
        var directory: URL
        var name: String
        var manifest: String
        var file: XcodeProj
        var targets: [Target]
    }

    struct Target {
        var target: PBXNativeTarget
        var module: String
        var kind: Module.Kind
    }

    func read(_ urls: [URL]) -> ExtractionResult {
        var result = ExtractionResult()

        // Pass 1: load projects, name modules.
        var projects: [Project] = []
        for url in urls {
            do {
                let file = try XcodeProj(pathString: url.path)
                let targets = (file.pbxproj.rootObject?.targets ?? []).compactMap { $0 as? PBXNativeTarget }.map { target in
                    Target(target: target, module: moduleName(of: target, in: file), kind: XcodeNaming.kind(productType: target.productType?.rawValue))
                }
                projects.append(Project(
                    url: url,
                    directory: url.deletingLastPathComponent(),
                    name: url.deletingPathExtension().lastPathComponent,
                    manifest: url.appendingPathComponent(file.projectFormat.fileName).relativePath(from: root),
                    file: file,
                    targets: targets.sorted { $0.module < $1.module }
                ))
            } catch {
                result.diagnostics.append(Diagnostic(.error, "Could not read the Xcode project: \(error)", file: url.relativePath(from: root)))
            }
        }

        let index = Index(projects)

        // Pass 2: modules, declared dependencies, sources.
        var owner: [String: String] = [:]
        for project in projects {
            for target in project.targets {
                if let other = owner[target.module] {
                    result.diagnostics.append(Diagnostic(
                        .warning, "Module '\(target.module)' is also built by '\(other)'; ignoring this one.", file: project.manifest
                    ))
                    continue
                }
                owner[target.module] = project.manifest
                read(target, in: project, index: index, into: &result)
            }
        }
        result.sources.sort { ($0.module, $0.directory) < ($1.module, $1.directory) }
        return result
    }

    // MARK: - One target

    func read(_ target: Target, in project: Project, index: Index, into result: inout ExtractionResult) {
        let native = target.target
        let sources = sourceLayouts(of: native, in: project, module: target.module)
        result.sources += sources
        result.manifests[target.module] = project.manifest
        result.graph.add(Module(
            name: target.module, kind: target.kind, origin: .firstParty,
            path: modulePath(sources, project: project), tags: ["project:\(project.name)"]
        ))

        func declare(_ module: Module) {
            result.graph.add(module)
            result.graph.addDeclaredDependency(from: target.module, to: module.name)
        }

        // Target dependencies, in this project or another one.
        for dependency in native.dependencies {
            if let dependencyTarget = dependency.target, let module = index.module(of: dependencyTarget) {
                declare(Module(name: module))
            } else if let proxy = dependency.targetProxy, let name = proxy.remoteInfo {
                if let module = index.module(named: name, in: proxyProject(proxy, from: project)) {
                    declare(Module(name: module))
                } else {
                    result.diagnostics.append(Diagnostic(
                        .warning, "Target '\(native.name)' depends on '\(name)', which isn't in any Xcode project under the root.",
                        file: project.manifest
                    ))
                }
            }
        }

        // Linked frameworks: built by another target, from the SDK, or prebuilt.
        let linked = native.buildPhases.compactMap { $0 as? PBXFrameworksBuildPhase }.flatMap { $0.files ?? [] }
        for file in linked.compactMap(\.file) {
            guard let fileName = (file.path ?? file.name).map({ ($0 as NSString).lastPathComponent }),
                  let name = XcodeNaming.linkedModuleName(fileName: fileName)
            else { continue }
            if let module = index.moduleBuilding(product: fileName) {
                declare(Module(name: module))
            } else if file.sourceTree == .sdkRoot || (file.path ?? "").contains("System/Library/Frameworks") {
                declare(Module(name: name, kind: .library, origin: .system))
            } else {
                declare(Module(name: name, kind: .library, origin: .externalPackage, tags: ["binary"]))
            }
        }

        // Swift package products.
        let localPackages = (project.file.pbxproj.rootObject?.localPackages ?? []).map {
            project.directory.appendingPathComponent($0.relativePath).relativePath(from: root)
        }
        for product in native.packageProductDependencies ?? [] {
            if let remote = product.package {
                let identity = remote.repositoryURL.map(XcodeNaming.packageIdentity) ?? remote.name ?? product.productName
                declare(Module(name: product.productName, kind: .library, origin: .externalPackage, tags: ["package:\(identity)"]))
            } else {
                // A local package: its manifest says which modules the product contains.
                result.productDependencies.append(ProductDependency(from: target.module, product: product.productName, packages: localPackages))
            }
        }
    }

    /// The project a cross-reference points into: another `.xcodeproj`, or this one.
    func proxyProject(_ proxy: PBXContainerItemProxy, from project: Project) -> URL? {
        if case .fileReference(let reference) = proxy.containerPortal,
           let path = try? reference.fullPath(sourceRoot: project.directory.path)
        {
            return URL(fileURLWithPath: path).canonical
        }
        return project.url.canonical
    }

    // MARK: - Module names

    /// Build settings of the target's Debug configuration (or its first one), on top of
    /// the project's, so a setting made project-wide still counts.
    func moduleName(of target: PBXNativeTarget, in file: XcodeProj) -> String {
        func settings(_ list: XCConfigurationList?) -> [String: String] {
            let configurations = list?.buildConfigurations ?? []
            let configuration = configurations.first { $0.name == "Debug" } ?? configurations.first
            return (configuration?.buildSettings ?? [:]).compactMapValues(\.stringValue)
        }
        let merged = settings(file.pbxproj.rootObject?.buildConfigurationList).merging(settings(target.buildConfigurationList)) { _, target in target }
        return XcodeNaming.moduleName(targetName: target.name, settings: merged)
    }

    // MARK: - Sources

    /// Where the target's sources are, for the import scanner.
    ///
    /// Classic targets list every file in their Sources build phase. Xcode 16's
    /// synchronized folders instead include a whole directory, minus "membership
    /// exceptions"; an exception set can also add files of a folder to a target that
    /// doesn't otherwise use that folder.
    func sourceLayouts(of target: PBXNativeTarget, in project: Project, module: String) -> [SourceLayout] {
        var layouts: [SourceLayout] = []
        let sourceRoot = project.directory.path

        let files = target.buildPhases.compactMap { $0 as? PBXSourcesBuildPhase }.flatMap { $0.files ?? [] }
            .compactMap { try? $0.file?.fullPath(sourceRoot: sourceRoot) }
            .map { URL(fileURLWithPath: $0).relativePath(from: root) }
            .filter { !$0.hasPrefix("/") }  // outside the root
        if !files.isEmpty {
            layouts.append(SourceLayout(module: module, directory: "", sourcePaths: files.sorted()))
        }

        let own = target.fileSystemSynchronizedGroups ?? []
        for group in synchronizedGroups(in: project) {
            guard let path = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
            let directory = URL(fileURLWithPath: path).relativePath(from: root)
            let exceptions = (group.exceptions ?? []).compactMap { $0 as? PBXFileSystemSynchronizedBuildFileExceptionSet }
                .filter { $0.target === target }
                .flatMap { $0.membershipExceptions ?? [] }
                .sorted()

            if own.contains(where: { $0 === group }) {
                layouts.append(SourceLayout(module: module, directory: directory, excludedPaths: exceptions))
            } else if !exceptions.isEmpty {
                layouts.append(SourceLayout(module: module, directory: directory, sourcePaths: exceptions))
            }
        }
        return layouts
    }

    /// Every synchronized folder in the project: used by some target, or sitting in the
    /// group tree.
    func synchronizedGroups(in project: Project) -> [PBXFileSystemSynchronizedRootGroup] {
        var groups: [PBXFileSystemSynchronizedRootGroup] = []
        func add(_ group: PBXFileSystemSynchronizedRootGroup) {
            if !groups.contains(where: { $0 === group }) { groups.append(group) }
        }
        for target in project.targets {
            (target.target.fileSystemSynchronizedGroups ?? []).forEach(add)
        }
        var queue: [PBXFileElement] = project.file.pbxproj.rootObject?.mainGroup.map { [$0] } ?? []
        while let element = queue.popLast() {
            if let group = element as? PBXFileSystemSynchronizedRootGroup {
                add(group)
            } else if let group = element as? PBXGroup {
                queue += group.children
            }
        }
        return groups
    }

    /// For `groups: paths:` in strata.yml: the first synchronized folder, or the deepest
    /// directory that holds all of the target's files, or the project's directory.
    func modulePath(_ layouts: [SourceLayout], project: Project) -> String {
        if let folder = layouts.first(where: { $0.sourcePaths == nil }) {
            return folder.directory
        }
        let directories = layouts.flatMap { $0.sourcePaths ?? [] }.map { ($0 as NSString).deletingLastPathComponent }
        guard var common = directories.first?.split(separator: "/") else {
            return project.directory.relativePath(from: root)
        }
        for directory in directories.dropFirst() {
            let parts = directory.split(separator: "/")
            common = Array(zip(common, parts).prefix { $0 == $1 }.map(\.0))
        }
        return common.joined(separator: "/")
    }
}

/// Lookups across all loaded projects.
struct Index {
    private var moduleByTarget: [ObjectIdentifier: String] = [:]
    private var modulesByProject: [String: [String: String]] = [:]
    private var moduleByProduct: [String: String] = [:]

    init(_ projects: [XcodeProjectReader.Project]) {
        for project in projects {
            for target in project.targets {
                moduleByTarget[ObjectIdentifier(target.target)] = target.module
                modulesByProject[project.url.canonical.path, default: [:]][target.target.name] = target.module
                if let product = target.target.product?.path.map({ ($0 as NSString).lastPathComponent }), moduleByProduct[product] == nil {
                    moduleByProduct[product] = target.module
                }
            }
        }
    }

    func module(of target: PBXTarget) -> String? {
        moduleByTarget[ObjectIdentifier(target)]
    }

    /// A target by name: in the given project if known, otherwise in any project.
    func module(named name: String, in project: URL?) -> String? {
        if let project, let module = modulesByProject[project.path]?[name] { return module }
        return modulesByProject.keys.sorted().lazy.compactMap { modulesByProject[$0]?[name] }.first
    }

    /// The target whose product is this file, e.g. `Networking.framework`.
    func moduleBuilding(product fileName: String) -> String? {
        moduleByProduct[fileName]
    }
}
#endif
