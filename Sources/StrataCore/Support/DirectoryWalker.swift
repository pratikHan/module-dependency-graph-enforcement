import Foundation

/// Walks a repository's directories, skipping the ones that never hold first-party
/// projects. Shared by the extractors, so they all skip the same places.
package enum DirectoryWalker {
    /// Directories that hold build output or third-party code.
    package static let skippedNames: Set<String> = ["DerivedData", "Pods", "Carthage", "node_modules"]

    package enum Decision {
        /// Keep walking inside this directory.
        case descend
        /// Don't look inside it (e.g. an `.xcodeproj` bundle).
        case skip
    }

    /// Calls `visit` for `root` and every directory below it, in no particular order.
    /// Hidden directories (`.build`, `.git`, `.swiftpm`), `skippedNames` and `excludedPaths`
    /// (relative to `root`) are never visited.
    package static func walk(_ root: URL, excludedPaths: [String] = [], visit: (URL) -> Decision) {
        let root = root.canonical
        let excluded = Set(excludedPaths.map { root.appendingPathComponent($0).canonical.path })
        guard visit(root) == .descend,
              let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        else { return }

        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let name = url.lastPathComponent
            if name.hasPrefix(".") || skippedNames.contains(name) || excluded.contains(url.canonical.path) || visit(url.canonical) == .skip {
                enumerator.skipDescendants()
            }
        }
    }
}
