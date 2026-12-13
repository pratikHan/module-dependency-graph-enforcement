import Foundation
import StrataCore
import StrataRules
import Testing

@Suite struct BaselineTests {
    func implicit(_ from: String, _ to: String, line: Int = 1) -> Violation {
        Violation(ruleID: "no_implicit_dependencies", severity: .error, from: from, to: to,
                  reason: "'\(from)' imports '\(to)' but doesn't declare it as a dependency.",
                  locations: [SourceLocation(file: "Sources/\(from)/F.swift", line: line)])
    }

    // MARK: Keys

    @Test func keysIgnoreLinesFilesAndWording() {
        var moved = implicit("A", "B", line: 40)
        moved.locations = [SourceLocation(file: "Elsewhere/G.swift", line: 2)]
        moved.reason = "Reworded."
        #expect(implicit("A", "B").key == moved.key)
        #expect(implicit("A", "B").key == "no_implicit_dependencies A -> B")
        #expect(implicit("A", "B").key != implicit("A", "C").key)
    }

    @Test func aCycleHasTheSameKeyFromAnyStartingModule() {
        let one = Violation(ruleID: "no_cycles", severity: .error, from: "A", to: "B", reason: "", cycle: ["A", "B", "C", "A"])
        let other = Violation(ruleID: "no_cycles", severity: .error, from: "B", to: "C", reason: "", cycle: ["B", "C", "A", "B"])
        #expect(one.key == other.key)
        #expect(one.key == "no_cycles A,B,C")
    }

    @Test func limitKeysNameTheMetricButNotTheValue() {
        let fanOut12 = Violation(ruleID: "limits", severity: .warning, from: "App", reason: "fan-out of 12", metric: "max_fan_out")
        let fanOut13 = Violation(ruleID: "limits", severity: .warning, from: "App", reason: "fan-out of 13", metric: "max_fan_out")
        let depth = Violation(ruleID: "limits", severity: .warning, from: "App", reason: "depth of 9", metric: "max_depth")
        #expect(fanOut12.key == fanOut13.key)
        #expect(fanOut12.key != depth.key)
    }

    // MARK: File

    @Test func encodingIsSortedDeduplicatedAndStable() {
        let baseline = Baseline(violations: [implicit("Z", "Y"), implicit("A", "B"), implicit("A", "B", line: 9)])
        let text = String(decoding: baseline.encoded(), as: UTF8.self)
        #expect(text == """
        {
          "entries" : [
            {
              "from" : "A",
              "key" : "no_implicit_dependencies A -> B",
              "reason" : "'A' imports 'B' but doesn't declare it as a dependency.",
              "rule" : "no_implicit_dependencies",
              "to" : "B"
            },
            {
              "from" : "Z",
              "key" : "no_implicit_dependencies Z -> Y",
              "reason" : "'Z' imports 'Y' but doesn't declare it as a dependency.",
              "rule" : "no_implicit_dependencies",
              "to" : "Y"
            }
          ],
          "version" : 1
        }

        """)
        #expect(Baseline(violations: [implicit("A", "B"), implicit("Z", "Y")]).encoded() == baseline.encoded())
    }

    @Test func loadRoundTripsAndRejectsBadFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("strata-baseline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let good = directory.appendingPathComponent("good.json")
        let baseline = Baseline(violations: [implicit("A", "B")])
        try baseline.encoded().write(to: good)
        #expect(try Baseline.load(from: good) == baseline)

        let corrupt = directory.appendingPathComponent("corrupt.json")
        try Data("{ nope".utf8).write(to: corrupt)
        #expect(throws: BaselineError.self) { try Baseline.load(from: corrupt) }

        let future = directory.appendingPathComponent("future.json")
        try Data(#"{"version": 2, "entries": []}"#.utf8).write(to: future)
        #expect { try Baseline.load(from: future) } throws: { "\($0)" == "future.json has version 2; this Strata reads version 1." }
    }

    // MARK: Comparison

    @Test func comparisonSplitsNewKnownAndFixed() {
        let known = Baseline(violations: [implicit("A", "B"), implicit("C", "D")]).keys
        let comparison = ViolationComparison([implicit("A", "B", line: 50), implicit("E", "F")], knownKeys: known)
        #expect(comparison.new.map(\.key) == ["no_implicit_dependencies E -> F"])
        #expect(comparison.known.map(\.key) == ["no_implicit_dependencies A -> B"])
        #expect(comparison.fixedKeys == ["no_implicit_dependencies C -> D"])
    }
}
