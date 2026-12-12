import Foundation
import StrataCore
@testable import StrataSPM
import Testing

/// Serves manifests from memory, keyed by directory name.
struct FakeLoader: ManifestLoading {
    var manifests: [String: PackageManifest]

    func loadManifest(packageDirectory: URL) async throws -> PackageManifest {
        guard let manifest = manifests[packageDirectory.lastPathComponent] else {
            throw ManifestLoadingError(packageDirectory: packageDirectory, message: "error: manifest parse error")
        }
        return manifest
    }
}

/// A temporary directory tree with empty `Package.swift` files at the given paths.
func makeTree(_ packagePaths: [String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("strata-test-\(UUID().uuidString)")
    for path in packagePaths {
        let directory = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("Package.swift"))
    }
    return root
}

@Suite struct SPMExtractorTests {
    @Test func discoversNestedPackagesAndSkipsBuildOutputAndExclusions() throws {
        let root = try makeTree([
            "",
            "Packages/Core",
            "Packages/Features",
            ".build/checkouts/Alamofire",
            "Pods/Something",
            "Examples/Demo",
        ])
        defer { try? FileManager.default.removeItem(at: root) }

        let found = PackageDiscovery.packageDirectories(in: root, excludedPaths: ["Examples"]).map { $0.relativePath(from: root) }
        #expect(found == ["", "Packages/Core", "Packages/Features"])
    }

    @Test func brokenManifestsBecomeDiagnosticsAndTheRestStillLoads() async throws {
        let root = try makeTree(["Good", "Broken"])
        defer { try? FileManager.default.removeItem(at: root) }

        let loader = FakeLoader(manifests: ["Good": PackageManifest(name: "Good", targets: [.init(name: "GoodModule")])])
        let result = try await SPMExtractor(loader: loader).extract(root: root)

        #expect(result.graph.moduleNames == ["GoodModule"])
        #expect(result.diagnostics == [Diagnostic(
            .error, "Could not read the package manifest:\nerror: manifest parse error", file: "Broken/Package.swift"
        )])
    }

    @Test func emptyDirectoryWarns() async throws {
        let root = try makeTree([])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await SPMExtractor(loader: FakeLoader(manifests: [:])).extract(root: root)
        #expect(result.graph.isEmpty)
        #expect(result.diagnostics.map(\.severity) == [.warning])
    }

    @Test func missingRootThrows() async {
        await #expect(throws: SPMExtractionError.self) {
            try await SPMExtractor().extract(root: URL(fileURLWithPath: "/does/not/exist"))
        }
    }

    @Test func resultIsTheSameWhateverOrderManifestsFinishLoading() async throws {
        let names = (0..<20).map { "P\($0)" }
        let root = try makeTree(names)
        defer { try? FileManager.default.removeItem(at: root) }

        var manifests: [String: PackageManifest] = [:]
        for name in names {
            manifests[name] = PackageManifest(name: name, targets: [.init(name: "\(name)Module")])
        }
        let serial = try await SPMExtractor(loader: FakeLoader(manifests: manifests), maxConcurrentLoads: 1).extract(root: root)
        let parallel = try await SPMExtractor(loader: FakeLoader(manifests: manifests), maxConcurrentLoads: 8).extract(root: root)
        #expect(serial.graph == parallel.graph)
        #expect(serial.sources == parallel.sources)
    }
}
