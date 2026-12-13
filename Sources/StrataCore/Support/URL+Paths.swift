import Foundation

extension URL {
    /// Absolute, with `..` and symlinks resolved, so the same directory always compares
    /// equal. On macOS `/tmp` is a symlink to `/private/tmp`, for example.
    package var canonical: URL {
        standardizedFileURL.resolvingSymlinksInPath()
    }

    /// This path relative to `base`, or "" when they're the same directory.
    package func relativePath(from base: URL) -> String {
        let path = canonical.path
        let basePath = base.canonical.path
        if path == basePath { return "" }
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
