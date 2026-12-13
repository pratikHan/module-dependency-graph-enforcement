import Foundation
import StrataTestSupport
import Testing

@Suite struct FormatOptionTests {
    @Test func jsonOnStdout() throws {
        let result = try CLI.run("check", Fixtures.url("spm-implicit-imports").path, "--format", "json")
        #expect(result.status == 1, "the exit code doesn't depend on the format")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        let summary = try #require(json["summary"] as? [String: Int])
        #expect(summary["errors"] == 1)
        #expect(summary["warnings"] == 1)
    }

    @Test func githubAnnotationsUseRepositoryRelativePaths() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports", into: "ios/app")
        let project = workspace.url("ios/app").path

        // Outside git, paths stay relative to the project.
        let plain = try CLI.run("check", project, "--format", "github")
        #expect(plain.stdout.hasPrefix("::error file=Sources/CheckoutFeature/Checkout.swift,line=2,"))

        try workspace.makeRepository()
        let result = try CLI.run("check", project, "--format", "github")
        #expect(result.status == 1)
        #expect(result.stdout == """
        ::error file=ios/app/Sources/CheckoutFeature/Checkout.swift,line=2,title=Strata%3A no_implicit_dependencies::CheckoutFeature → Networking: 'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
        ::warning file=ios/app/Package.swift,title=Strata%3A no_unused_dependencies::CheckoutFeature → Analytics: 'CheckoutFeature' declares a dependency on 'Analytics' but never imports it.
        ✗ 1 error, 1 warning in 7 modules (12 dependencies).

        """)
    }

    @Test func extraReportsAreWrittenAlongsideStdout() throws {
        let workspace = try Workspace(fixture: "spm-import-cycle")
        let sarif = workspace.url("out/strata.sarif")
        let junit = workspace.url("out/junit.xml")
        try FileManager.default.createDirectory(at: workspace.url("out"), withIntermediateDirectories: true)

        let result = try CLI.run("check", workspace.root.path, "--report", "sarif=\(sarif.path)", "--report", "junit=\(junit.path)")
        #expect(result.status == 1)
        #expect(result.stdout.contains("✗ no_cycles · error · 2"), "stdout keeps the default text format")
        #expect(try String(contentsOf: sarif, encoding: .utf8).contains(#""version" : "2.1.0""#))
        #expect(try String(contentsOf: junit, encoding: .utf8).contains(#"<testsuite name="no_cycles" tests="2" failures="2""#))
    }

    @Test func badFormatArgumentsAreUsageErrors() throws {
        let path = Fixtures.url("spm-layered").path
        let badFormat = try CLI.run("check", path, "--format", "xml")
        #expect(badFormat.status == 64, "ArgumentParser's exit code for usage errors (EX_USAGE)")
        #expect(badFormat.stderr.contains("--format"))
        #expect(try CLI.run("check", path, "--report", "sarif").status == 64, "missing =path")
        #expect(try CLI.run("check", path, "--report", "pdf=out.pdf").status == 64)
    }

    @Test func unwritableReportPathExitsTwo() throws {
        let result = try CLI.run("check", Fixtures.url("spm-layered").path, "--report", "json=/does/not/exist/out.json")
        #expect(result.status == 2)
        #expect(result.stderr.hasPrefix("error: Couldn't write /does/not/exist/out.json"))
    }
}
