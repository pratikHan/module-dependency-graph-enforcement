import Foundation
import StrataCore
import StrataRules

/// Everything about a run as JSON, for scripts and dashboards (FR-20).
///
/// The shape is versioned (`formatVersion`) and documented by the `Output` types below.
/// Keys are sorted and absent values are omitted, so the output is stable byte for byte.
public struct JSONReporter: Reporter {
    public static let formatVersion = 1

    public init() {}

    public func render(_ report: Report) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // The output types hold only strings, numbers and arrays, so encoding can't fail.
        let data = try! encoder.encode(Output(report))
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    struct Output: Encodable {
        var formatVersion = JSONReporter.formatVersion
        var tool = Tool()
        var configFile: String?
        var summary: Summary
        var violations: [OutputViolation]
        var exempted: [Exempted]
        var unusedExceptions: [OutputException]
        var diagnostics: [OutputDiagnostic]
        var comparisons: [Comparison]
        var rules: [RuleDescriptor]

        init(_ report: Report) {
            let result = report.result
            configFile = report.configFile
            summary = Summary(
                errors: result.errorCount, warnings: result.warningCount, exempted: result.exempted.count,
                modules: report.moduleCount, dependencies: report.dependencyCount
            )
            violations = result.violations.map { OutputViolation($0, locations: report.locations(of: $0)) }
            exempted = result.exempted.map {
                Exempted(key: $0.violation.key, rule: $0.violation.ruleID, from: $0.violation.from, to: $0.violation.to,
                         exception: OutputException($0.exception))
            }
            unusedExceptions = result.unusedExceptions.map(OutputException.init)
            diagnostics = report.diagnostics.map {
                OutputDiagnostic(severity: $0.severity.rawValue, message: $0.message, file: $0.file, line: $0.line)
            }
            comparisons = report.comparisons.map(Comparison.init)
            rules = report.allRules
        }
    }

    struct Tool: Encodable {
        var name = "strata"
        var version = Strata.version
    }

    struct Summary: Encodable {
        var errors: Int
        var warnings: Int
        var exempted: Int
        var modules: Int
        var dependencies: Int
    }

    struct OutputViolation: Encodable {
        var key: String
        var rule: String
        var severity: String
        var from: String
        var to: String?
        var reason: String
        var hint: String?
        var locations: [OutputLocation]
        var cycle: [String]?
        var metric: String?

        init(_ violation: Violation, locations: [(file: String, line: Int?)]) {
            key = violation.key
            rule = violation.ruleID
            severity = violation.severity.rawValue
            from = violation.from
            to = violation.to
            reason = violation.reason
            hint = violation.hint
            self.locations = locations.map { OutputLocation(file: $0.file, line: $0.line) }
            cycle = violation.cycle
            metric = violation.metric
        }
    }

    struct OutputLocation: Encodable {
        var file: String
        var line: Int?
    }

    struct Exempted: Encodable {
        var key: String
        var rule: String
        var from: String
        var to: String?
        var exception: OutputException
    }

    struct OutputException: Encodable {
        var from: String
        var to: String
        var rule: String?
        var reason: String
        var line: Int?

        init(_ exception: StrataConfig.Exception) {
            from = exception.from.pattern
            to = exception.to.pattern
            rule = exception.rule
            reason = exception.reason
            line = exception.line
        }
    }

    struct OutputDiagnostic: Encodable {
        var severity: String
        var message: String
        var file: String?
        var line: Int?
    }

    struct Comparison: Encodable {
        var kind: String
        var file: String?
        var ref: String?
        var commit: String?
        var hidden: Int
        var fixed: [Baseline.Entry]?

        init(_ comparison: Report.Comparison) {
            hidden = comparison.hiddenCount
            switch comparison.source {
            case .baseline(let file):
                kind = "baseline"
                self.file = file
                fixed = comparison.fixed
            case .since(let ref, let commit):
                kind = "since"
                self.ref = ref
                self.commit = commit
            }
        }
    }
}
