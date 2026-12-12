import Foundation
@testable import StrataSPM
import Testing

@Suite struct ManifestDecodingTests {
    /// Trimmed from real `swift package dump-package` output.
    let json = """
    {
      "name": "App",
      "toolsVersion": { "_version": "5.9.0" },
      "dependencies": [
        { "fileSystem": [ { "identity": "lib", "path": "/repo/Lib", "productFilter": null } ] },
        { "sourceControl": [ { "identity": "swift-collections",
                               "location": { "remote": [ { "urlString": "https://github.com/apple/swift-collections" } ] },
                               "requirement": { "range": [ { "lowerBound": "1.1.0", "upperBound": "2.0.0" } ] } } ] },
        { "registry": [ { "identity": "acme.toolkit" } ] }
      ],
      "products": [ { "name": "AppKit", "targets": ["App", "Helper"], "type": { "library": ["automatic"] } } ],
      "targets": [
        { "name": "App", "type": "regular", "exclude": [], "resources": [], "settings": [],
          "dependencies": [
            { "byName": ["Helper", null] },
            { "product": ["LibProduct", "Lib", null, null] },
            { "product": ["OrderedCollections", null, null, null] },
            { "target": ["Custom", { "platformNames": ["ios"] }] }
          ] },
        { "name": "Helper", "type": "regular", "path": "Sources/Custom/dir", "exclude": ["README.md"], "sources": ["a.swift"], "dependencies": [] },
        { "name": "Future", "type": "someNewKind", "dependencies": [] },
        { "name": "AppTests", "type": "test" }
      ]
    }
    """

    @Test func decodesEverythingStrataNeeds() throws {
        let manifest = try JSONDecoder().decode(PackageManifest.self, from: Data(json.utf8))

        #expect(manifest.name == "App")
        #expect(manifest.dependencies == [
            .init(identity: "lib", location: .fileSystem(path: "/repo/Lib")),
            .init(identity: "swift-collections", location: .remote),
            .init(identity: "acme.toolkit", location: .remote),
        ])
        #expect(manifest.products == [.init(name: "AppKit", targets: ["App", "Helper"])])
        #expect(manifest.targets[0].dependencies == [
            .byName("Helper"),
            .product(name: "LibProduct", package: "Lib"),
            .product(name: "OrderedCollections", package: nil),
            .target("Custom"),
        ])
        #expect(manifest.targets[1] == .init(
            name: "Helper", path: "Sources/Custom/dir", exclude: ["README.md"], sources: ["a.swift"]
        ))
    }

    @Test func toleratesUnknownTargetKindsAndMissingFields() throws {
        let manifest = try JSONDecoder().decode(PackageManifest.self, from: Data(json.utf8))
        #expect(manifest.targets[2].kind == .regular)
        #expect(manifest.targets[3] == .init(name: "AppTests", kind: .test))
    }
}
