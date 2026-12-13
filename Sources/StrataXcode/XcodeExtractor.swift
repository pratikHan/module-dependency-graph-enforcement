import Foundation
import StrataCore

/// Builds a `ModuleGraph` from every Xcode project under a directory (FR-2).
///
/// Reads both formats: `project.pbxproj`, and the JSON `project.xcproj` introduced with
/// Xcode 27. Each native target becomes a module; its declared dependencies are its target
/// dependencies (including ones in other projects), the frameworks it links, and the
/// Swift package products it uses.
///
/// Products of *local* Swift packages can't be resolved to modules here, since that needs
/// the package's manifest. They're returned as `productDependencies` for the project
/// extractor, which also runs the SPM extractor.
public struct XcodeExtractor: Sendable {
    /// Paths relative to the root to skip when looking for projects.
    public var excludedPaths: [String]

    public init(excludedPaths: [String] = []) {
        self.excludedPaths = excludedPaths
    }

    /// `.xcodeproj` bundles under `root`, sorted by path. Workspaces aren't read: the
    /// projects they list are found by walking the directory anyway.
    public func projectPaths(in root: URL) -> [URL] {
        var found: [URL] = []
        DirectoryWalker.walk(root, excludedPaths: excludedPaths) { directory in
            switch directory.pathExtension {
            case "xcodeproj":
                found.append(directory)
                return .skip
            case "xcworkspace", "xcassets", "xcframework", "framework", "bundle", "app":
                return .skip
            default:
                return .descend
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    public func extract(root: URL) -> ExtractionResult {
        let root = root.canonical
        let projects = projectPaths(in: root)
        guard !projects.isEmpty else { return ExtractionResult() }
        #if canImport(XcodeProj)
        return XcodeProjectReader(root: root).read(projects)
        #else
        return ExtractionResult(diagnostics: [Diagnostic(.warning, "Xcode projects can only be read on macOS; skipping \(projects.count).")])
        #endif
    }
}
