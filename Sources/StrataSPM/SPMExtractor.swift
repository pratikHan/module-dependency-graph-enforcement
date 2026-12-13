import Foundation
import StrataCore

/// Builds a `ModuleGraph` from every Swift package under a directory (FR-1).
///
///     let result = try await SPMExtractor().extract(root: repoURL)
///     result.graph        // modules and declared dependencies
///     result.sources      // where each module's sources live, for the import scanner
///     result.diagnostics  // manifests that failed to load, duplicate module names, …
public struct SPMExtractor: Sendable {
    public var loader: any ManifestLoading
    /// Paths relative to the root to skip when looking for packages.
    public var excludedPaths: [String]
    /// How many `dump-package` processes run at once.
    public var maxConcurrentLoads: Int
    /// Warn when there's no Package.swift. Off when Xcode projects are read too, since a
    /// pure Xcode repository has no packages.
    public var warnsWhenEmpty: Bool

    public init(
        loader: any ManifestLoading = SwiftPMManifestLoader(),
        excludedPaths: [String] = [],
        maxConcurrentLoads: Int = ProcessInfo.processInfo.activeProcessorCount,
        warnsWhenEmpty: Bool = true
    ) {
        self.loader = loader
        self.excludedPaths = excludedPaths
        self.maxConcurrentLoads = max(1, maxConcurrentLoads)
        self.warnsWhenEmpty = warnsWhenEmpty
    }

    public func extract(root: URL) async throws -> ExtractionResult {
        let root = root.canonical
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SPMExtractionError.notADirectory(root.path)
        }

        let directories = PackageDiscovery.packageDirectories(in: root, excludedPaths: excludedPaths)
        var diagnostics: [Diagnostic] = []
        if directories.isEmpty && warnsWhenEmpty {
            diagnostics.append(Diagnostic(.warning, "No Package.swift found under \(root.path)."))
        }

        var packages: [LoadedPackage] = []
        for (directory, outcome) in await loadManifests(in: directories) {
            switch outcome {
            case .success(let manifest):
                packages.append(LoadedPackage(directory: directory, manifest: manifest))
            case .failure(let error):
                let path = directory.relativePath(from: root)
                diagnostics.append(Diagnostic(
                    .error,
                    "Could not read the package manifest:\n\(error)",
                    file: path.isEmpty ? "Package.swift" : path + "/Package.swift"
                ))
            }
        }

        var result = SPMGraphBuilder.build(packages: packages, root: root)
        result.diagnostics = diagnostics + result.diagnostics
        return result
    }

    /// Loads manifests in parallel, at most `maxConcurrentLoads` at a time, and returns
    /// them in the same order as `directories`.
    private func loadManifests(in directories: [URL]) async -> [(URL, Result<PackageManifest, any Error>)] {
        let loader = self.loader
        var outcomes = [Result<PackageManifest, any Error>?](repeating: nil, count: directories.count)

        await withTaskGroup(of: (Int, Result<PackageManifest, any Error>).self) { group in
            var next = 0
            func startNext() {
                guard next < directories.count else { return }
                let index = next
                next += 1
                group.addTask {
                    do {
                        return (index, .success(try await loader.loadManifest(packageDirectory: directories[index])))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }

            for _ in 0..<maxConcurrentLoads {
                startNext()
            }
            for await (index, outcome) in group {
                outcomes[index] = outcome
                startNext()
            }
        }
        return zip(directories, outcomes.map { $0! }).map { ($0, $1) }
    }
}

public enum SPMExtractionError: Error, CustomStringConvertible {
    case notADirectory(String)

    public var description: String {
        switch self {
        case .notADirectory(let path): "Not a directory: \(path)"
        }
    }
}
