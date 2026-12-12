import Foundation

/// Finds every Swift package under a directory: the root package, if any, plus nested
/// local packages in multi-package repositories.
enum PackageDiscovery {
    /// Directories that hold build output or third-party code, never first-party packages.
    static let skippedDirectoryNames: Set<String> = ["DerivedData", "Pods", "Carthage", "node_modules"]

    /// Package directories under `root`, sorted by relative path.
    ///
    /// - Parameter excludedPaths: paths relative to `root` whose contents are skipped,
    ///   e.g. `["Tests/Fixtures"]`.
    static func packageDirectories(in root: URL, excludedPaths: [String] = []) -> [URL] {
        let root = root.canonical
        let excluded = Set(excludedPaths.map { root.appendingPathComponent($0).canonical.path })
        var found: [URL] = []

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else { return [] }

        if FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
            found.append(root)
        }

        for case let url as URL in enumerator {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { continue }
            let name = url.lastPathComponent
            // Hidden directories include .build (with dependency checkouts), .git and .swiftpm.
            if name.hasPrefix(".") || skippedDirectoryNames.contains(name) || excluded.contains(url.canonical.path) {
                enumerator.skipDescendants()
                continue
            }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
                found.append(url.canonical)
            }
        }
        return found.sorted { $0.path < $1.path }
    }
}

extension URL {
    /// Absolute, with `..` and symlinks resolved, so the same directory always compares
    /// equal. On macOS `/tmp` is a symlink to `/private/tmp`, for example.
    var canonical: URL {
        standardizedFileURL.resolvingSymlinksInPath()
    }

    /// This path relative to `base`, or "" when they're the same directory.
    func relativePath(from base: URL) -> String {
        let path = canonical.path
        let basePath = base.canonical.path
        if path == basePath { return "" }
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
