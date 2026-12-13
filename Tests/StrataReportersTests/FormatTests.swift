import Foundation
import StrataCore
@testable import StrataReporters
import StrataRules
import Testing
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Snapshot tests: the exact output of every format for the same report (NFR-6).
@Suite struct FormatSnapshotTests {
    @Test(arguments: ReportFormat.allCases)
    func format(_ format: ReportFormat) {
        let fileExtension = ["text": "txt", "json": "json", "sarif": "sarif", "junit": "xml", "github": "txt", "xcode": "txt"][format.rawValue]!
        assertSnapshot(format.reporter().render(sampleReport), named: "sample.\(format.rawValue).\(fileExtension)")
    }

    @Test func outputIsDeterministic() {
        for format in ReportFormat.allCases {
            #expect(format.reporter().render(sampleReport) == format.reporter().render(sampleReport))
        }
    }
}

@Suite struct SARIFTests {
    func log() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(SARIFReporter().render(sampleReport).utf8)) as? [String: Any])
    }

    @Test func everyResultPointsAtItsRuleAndHasALocation() throws {
        let run = try #require((try log()["runs"] as? [[String: Any]])?.first)
        let rules = try #require((run["tool"] as? [String: Any])?["driver"] as? [String: Any])["rules"] as? [[String: Any]]
        let results = try #require(run["results"] as? [[String: Any]])
        #expect(results.count == 3)
        for result in results {
            let index = try #require(result["ruleIndex"] as? Int)
            #expect(rules?[index]["id"] as? String == result["ruleId"] as? String)
            #expect((result["locations"] as? [Any])?.count == 1, "GitHub code scanning needs a location")
        }
    }

    @Test func pathsAreRepositoryRelativeAndURIEncoded() throws {
        let text = SARIFReporter().render(sampleReport)
        #expect(text.contains(#""uri" : "ios/Sources/Search%20Feature/Search.swift""#))
        #expect(text.contains(#""uri" : "ios/Packages/Checkout/Package.swift""#), "location-less violations point at the manifest")
    }

    @Test func fingerprintsAreTheStableKeys() {
        #expect(SARIFReporter().render(sampleReport).contains(#""strataKey/v1" : "no_cycles Core,Utilities""#))
    }
}

@Suite struct JUnitTests {
    final class Counter: NSObject, XMLParserDelegate {
        var testcases = 0
        var failures = 0
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "testcase" { testcases += 1 }
            if name == "failure" { failures += 1 }
        }
    }

    @Test func wellFormedWithOneFailurePerError() throws {
        let parser = XMLParser(data: Data(JUnitReporter().render(sampleReport).utf8))
        let counter = Counter()
        parser.delegate = counter
        #expect(parser.parse(), "\(parser.parserError.map(String.init(describing:)) ?? "")")
        // 3 violations + 1 passing case for the rule without violations (layers).
        #expect(counter.testcases == 4)
        #expect(counter.failures == 2, "warnings aren't failures")
    }

    @Test func escaping() {
        #expect(JUnitReporter().escape(#"a & "b" <c> 'd'"#) == "a &amp; &quot;b&quot; &lt;c&gt; 'd'")
    }
}

@Suite struct GitHubTests {
    @Test func escapingFollowsGitHubsToolkit() {
        let reporter = GitHubReporter()
        #expect(reporter.escapeData("100%\nnext\r") == "100%25%0Anext%0D")
        #expect(reporter.escapeProperty("Strata: a,b") == "Strata%3A a%2Cb")
        #expect(reporter.command("error", ["title": "T", "file": "a.swift", "line": "3"], "m") == "::error file=a.swift,line=3,title=T::m")
    }

    @Test func oneAnnotationPerViolationThenTheSummary() {
        let lines = GitHubReporter().render(sampleReport).split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("::error ") }.count == 2)
        #expect(lines.filter { $0.hasPrefix("::warning ") }.count == 3, "a violation, a diagnostic and an unused exception")
        #expect(lines.last == "✗ 2 new errors, 1 new warning in 12 modules (30 dependencies).")
    }
}

@Suite struct XcodeFormatTests {
    @Test func absolutePathsWhenTheRootIsKnown() {
        var report = sampleReport
        report.rootDirectory = "/Users/me/ShopApp"
        let lines = XcodeReporter().render(report).split(separator: "\n")
        #expect(lines.contains("/Users/me/ShopApp/Sources/Core/Core.swift:1: error: no_cycles: Core → Utilities → Core: Dependency cycle: Core → Utilities → Core."))
        #expect(lines.contains { $0.hasPrefix("/Users/me/ShopApp/Packages/Checkout/Package.swift: warning: ") })
    }
}
