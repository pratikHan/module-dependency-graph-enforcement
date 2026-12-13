import Foundation
import StrataCore

/// Finds every Swift package under a directory: the root package, if any, plus nested
/// local packages in multi-package repositories.
enum PackageDiscovery {
    /// Package directories under `root`, sorted by path.
    ///
    /// - Parameter excludedPaths: paths relative to `root` whose contents are skipped,
    ///   e.g. `["Tests/Fixtures"]`.
    static func packageDirectories(in root: URL, excludedPaths: [String] = []) -> [URL] {
        var found: [URL] = []
        DirectoryWalker.walk(root, excludedPaths: excludedPaths) { directory in
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
                found.append(directory)
            }
            return .descend
        }
        return found.sorted { $0.path < $1.path }
    }
}
