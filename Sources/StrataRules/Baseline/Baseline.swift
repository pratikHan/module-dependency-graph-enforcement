import Foundation

/// Known violations recorded in `strata-baseline.json` (FR-12).
///
/// A legacy codebase can adopt Strata without fixing everything first: record today's
/// violations, and `strata check` fails only on new ones. The file is meant to be
/// committed and to shrink over time.
public struct Baseline: Hashable, Sendable, Codable {
    public static let fileName = "strata-baseline.json"
    public static let currentVersion = 1

    public var version = Baseline.currentVersion
    /// Sorted by key.
    public private(set) var entries: [Entry]

    /// One recorded violation. Besides the key, it keeps enough to be readable in a diff.
    public struct Entry: Hashable, Sendable, Codable {
        public var key: String
        public var rule: String
        public var from: String
        public var to: String?
        public var reason: String

        public init(key: String, rule: String, from: String, to: String?, reason: String) {
            self.key = key
            self.rule = rule
            self.from = from
            self.to = to
            self.reason = reason
        }
    }

    public init(violations: [Violation]) {
        self.init(entries: violations.map {
            Entry(key: $0.key, rule: $0.ruleID, from: $0.from, to: $0.to, reason: $0.reason)
        })
    }

    public init(entries: [Entry]) {
        // One entry per key: two violations with the same key are the same problem.
        var seen: Set<String> = []
        self.entries = entries.filter { seen.insert($0.key).inserted }.sorted { $0.key < $1.key }
    }

    public var keys: Set<String> { Set(entries.map(\.key)) }

    // MARK: - File

    /// Pretty-printed with sorted keys and no timestamp: the same violations always
    /// produce the same bytes, so the file diffs cleanly in code review (NFR-5).
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Encoding plain strings and ints can't fail.
        return try! encoder.encode(self) + Data("\n".utf8)
    }

    public static func load(from url: URL) throws -> Baseline {
        let data = try Data(contentsOf: url)
        let baseline: Baseline
        do {
            baseline = try JSONDecoder().decode(Baseline.self, from: data)
        } catch {
            throw BaselineError("\(url.lastPathComponent) is not a valid baseline file. Delete it and run `strata baseline` to recreate it.")
        }
        guard baseline.version == currentVersion else {
            throw BaselineError("\(url.lastPathComponent) has version \(baseline.version); this Strata reads version \(currentVersion).")
        }
        return Baseline(entries: baseline.entries)
    }
}

public struct BaselineError: Error, CustomStringConvertible {
    public let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// Splits current violations into new and already-known ones, against a set of known
/// keys: a baseline file, or the violations of an older version of the project.
public struct ViolationComparison: Sendable {
    /// Not known before: these are what count.
    public var new: [Violation]
    /// Already known: hidden from the report.
    public var known: [Violation]
    /// Known keys with no current violation: fixed since.
    public var fixedKeys: Set<String>

    public init(_ violations: [Violation], knownKeys: Set<String>) {
        new = violations.filter { !knownKeys.contains($0.key) }
        known = violations.filter { knownKeys.contains($0.key) }
        fixedKeys = knownKeys.subtracting(violations.map(\.key))
    }
}
