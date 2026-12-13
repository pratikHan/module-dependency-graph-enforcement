import Foundation
import Testing

/// Compares `text` with `Snapshots/<name>`. Set STRATA_RECORD_SNAPSHOTS=1 to (re)write the
/// file instead; a missing snapshot is recorded and reported as a failure, so new
/// snapshots are always reviewed before they're trusted.
func assertSnapshot(_ text: String, named name: String, filePath: String = #filePath, sourceLocation: SourceLocation = #_sourceLocation) {
    let url = URL(fileURLWithPath: filePath).deletingLastPathComponent().appendingPathComponent("Snapshots/\(name)")
    let record = ProcessInfo.processInfo.environment["STRATA_RECORD_SNAPSHOTS"] == "1"
    guard !record, let expected = try? String(contentsOf: url, encoding: .utf8) else {
        try? text.write(to: url, atomically: true, encoding: .utf8)
        Issue.record("Recorded snapshot \(name). Review it, then run the tests again.", sourceLocation: sourceLocation)
        return
    }
    if text != expected {
        let actual = text.split(separator: "\n", omittingEmptySubsequences: false)
        let wanted = expected.split(separator: "\n", omittingEmptySubsequences: false)
        let line = zip(actual, wanted).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(actual.count, wanted.count)
        let got = line < actual.count ? String(actual[line]) : "<end>"
        let want = line < wanted.count ? String(wanted[line]) : "<end>"
        Issue.record("Snapshot \(name) differs at line \(line + 1):\n  expected: \(want)\n  actual:   \(got)", sourceLocation: sourceLocation)
    }
}
