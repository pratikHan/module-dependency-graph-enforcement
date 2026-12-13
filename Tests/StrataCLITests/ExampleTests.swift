import Foundation
import StrataTestSupport
import Testing

/// Keeps Examples/RottingShop/README.md honest: its `$ strata check` block must be
/// exactly what Strata prints for the example.
@Suite struct ExampleTests {
    static let example = Fixtures.root.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Examples/RottingShop")

    @Test func readmeShowsTheRealCheckOutput() throws {
        let readme = try String(contentsOf: Self.example.appendingPathComponent("README.md"), encoding: .utf8)
        let start = try #require(readme.range(of: "```\n$ strata check\n"))
        let end = try #require(readme.range(of: "```", range: start.upperBound..<readme.endIndex))
        let documented = String(readme[start.upperBound..<end.lowerBound])

        let result = try CLI.run("check", Self.example.path)
        #expect(result.status == 1)
        #expect(result.stdout == documented)
    }
}
