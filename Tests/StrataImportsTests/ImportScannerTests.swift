import Foundation
import StrataCore
import StrataImports
import Testing

/// A temporary directory with the given files (path → contents).
func makeFiles(_ files: [String: String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("strata-imports-\(UUID().uuidString)")
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    return root
}

@Suite struct ImportScannerTests {
    @Test func collectsFilesHonoringExcludesExplicitSourcesAndHiddenFiles() throws {
        let root = try makeFiles([
            "Sources/Custom/A.swift": "import A",
            "Sources/Custom/Nested/B.swift": "import B",
            "Sources/Custom/dir/OtherTarget.swift": "import NotMine",
            "Sources/Custom/Notes.md": "import NotSwift",
            "Sources/Custom/.hidden/H.swift": "import Hidden",
            "Sources/Custom/Legacy.m": "@import ObjC;",
            "Sources/Picky/Yes.swift": "import Yes",
            "Sources/Picky/No.swift": "import No",
        ])
        defer { try? FileManager.default.removeItem(at: root) }

        let result = ImportScanner().scan(root: root, sources: [
            SourceLayout(module: "Custom", directory: "Sources/Custom", excludedPaths: ["dir"]),
            SourceLayout(module: "Picky", directory: "Sources/Picky", sourcePaths: ["Yes.swift"]),
        ])
        #expect(result.files.map(\.file) == [
            "Sources/Custom/A.swift",
            "Sources/Custom/Legacy.m",
            "Sources/Custom/Nested/B.swift",
            "Sources/Picky/Yes.swift",
        ])
        #expect(result.files.flatMap(\.imports).map(\.module) == ["A", "ObjC", "B", "Yes"])
        #expect(result.diagnostics.isEmpty)

        let swiftOnly = ImportScanner(includeObjectiveC: false).scan(root: root, sources: [
            SourceLayout(module: "Custom", directory: "Sources/Custom", excludedPaths: ["dir"]),
        ])
        #expect(!swiftOnly.files.map(\.file).contains("Sources/Custom/Legacy.m"))
    }

    @Test func missingSourceDirectoryIsAWarning() throws {
        let root = try makeFiles([:])
        defer { try? FileManager.default.removeItem(at: root) }
        let result = ImportScanner().scan(root: root, sources: [SourceLayout(module: "Ghost", directory: "Sources/Ghost")])
        #expect(result.diagnostics == [Diagnostic(.warning, "Source directory of module 'Ghost' not found: Sources/Ghost")])
    }

    @Test func applyAddsEdgesWithLocationsAndClassifiesSystemModules() {
        var graph = ModuleGraph()
        graph.addDeclaredDependency(from: "Feature", to: "Domain")
        ImportScanResult(files: [
            ScannedFile(module: "Feature", file: "Sources/Feature/A.swift", imports: [
                ImportStatement(module: "Domain", line: 1),
                ImportStatement(module: "UIKit", line: 2),
                ImportStatement(module: "Networking", line: 3),
            ]),
            ScannedFile(module: "Domain", file: "Sources/Domain/D.swift", imports: [
                ImportStatement(module: "Shared", line: 1, attributes: ["_exported"]),
            ]),
        ], diagnostics: []).apply(to: &graph)

        #expect(graph.dependency(from: "Feature", to: "Domain")?.isImplicit == false)
        #expect(graph.dependency(from: "Feature", to: "Networking")?.isImplicit == true)
        #expect(graph.dependency(from: "Feature", to: "UIKit")?.importLocations == [SourceLocation(file: "Sources/Feature/A.swift", line: 2)])
        #expect(graph["UIKit"]?.origin == .system)
        #expect(graph["Networking"]?.origin == .unknown)
        #expect(graph.dependency(from: "Domain", to: "Shared")?.isReexported == true)
    }
}
