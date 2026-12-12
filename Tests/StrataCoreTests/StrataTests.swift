import Foundation
import StrataCore
import StrataTestSupport
import Testing

@Test func versionIsSet() {
    #expect(!Strata.version.isEmpty)
}

@Test(arguments: ["spm-layered", "spm-implicit-imports", "spm-import-cycle"])
func fixtureExists(name: String) {
    let manifest = Fixtures.url(name).appendingPathComponent("Package.swift")
    #expect(FileManager.default.fileExists(atPath: manifest.path))
}
