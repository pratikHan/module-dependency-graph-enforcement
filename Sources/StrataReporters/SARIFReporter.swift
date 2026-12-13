import Foundation
import StrataCore
import StrataRules

/// SARIF 2.1.0 (FR-20): the standard format for static-analysis results. Uploaded to
/// GitHub code scanning, violations appear as alerts on the pull request's diff.
///
/// - Every rule that ran is listed under `tool.driver.rules`, with its default level.
/// - Each result's `partialFingerprints` holds the violation's stable key, so GitHub
///   recognizes the same alert across commits even when line numbers change.
/// - Paths are relative to the repository root (`Report.repositoryPathPrefix`).
public struct SARIFReporter: Reporter {
    public static let informationURI = "https://github.com/pratikHan/module-dependency-graph-enforcement"

    public init() {}

    public func render(_ report: Report) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try! encoder.encode(Log(report))
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    struct Log: Encodable {
        var schema = "https://json.schemastore.org/sarif-2.1.0.json"
        var version = "2.1.0"
        var runs: [Run]

        enum CodingKeys: String, CodingKey {
            case schema = "$schema", version, runs
        }

        init(_ report: Report) {
            runs = [Run(report)]
        }
    }

    struct Run: Encodable {
        var tool: Tool
        var invocations: [Invocation]
        var results: [Result]

        init(_ report: Report) {
            let rules = report.allRules
            let index = Dictionary(uniqueKeysWithValues: rules.enumerated().map { ($1.id, $0) })
            let prefix = report.repositoryPathPrefix

            tool = Tool(driver: Driver(rules: rules.map(Rule.init)))
            // Config and extraction warnings aren't results about the code; SARIF calls
            // them tool notifications.
            invocations = [Invocation(toolExecutionNotifications: (report.diagnostics + report.unusedExceptionWarnings).map { diagnostic in
                Notification(
                    level: diagnostic.severity.rawValue,
                    message: Message(text: diagnostic.message),
                    locations: diagnostic.file.map { [Location(prefix + $0, line: diagnostic.line)] }
                )
            })]
            results = report.result.violations.map { violation in
                let locations = report.locations(of: violation).map { Location(prefix + $0.file, line: $0.line) }
                var text = violation.reason
                if let hint = violation.hint { text += " " + hint }
                return Result(
                    ruleId: violation.ruleID,
                    ruleIndex: index[violation.ruleID]!,
                    level: violation.severity.rawValue,
                    message: Message(text: text),
                    // The first location is where the alert shows; the rest (e.g. the other
                    // imports in a cycle) are related.
                    locations: Array(locations.prefix(1)),
                    relatedLocations: locations.count > 1
                        ? locations.dropFirst().enumerated().map { offset, location in
                            var related = location
                            related.id = offset + 1
                            return related
                        }
                        : nil,
                    partialFingerprints: ["strataKey/v1": violation.key]
                )
            }
        }
    }

    struct Tool: Encodable {
        var driver: Driver
    }

    struct Driver: Encodable {
        var name = "Strata"
        var version = Strata.version
        var informationUri = SARIFReporter.informationURI
        var rules: [Rule]
    }

    struct Rule: Encodable {
        var id: String
        var shortDescription: Message
        var defaultConfiguration: Configuration

        init(_ rule: RuleDescriptor) {
            id = rule.id
            shortDescription = Message(text: rule.description)
            defaultConfiguration = Configuration(level: rule.severity == .error ? "error" : "warning")
        }
    }

    struct Configuration: Encodable {
        var level: String
    }

    struct Invocation: Encodable {
        var executionSuccessful = true
        var toolExecutionNotifications: [Notification]
    }

    struct Notification: Encodable {
        var level: String
        var message: Message
        var locations: [Location]?
    }

    struct Result: Encodable {
        var ruleId: String
        var ruleIndex: Int
        var level: String
        var message: Message
        var locations: [Location]
        var relatedLocations: [Location]?
        var partialFingerprints: [String: String]
    }

    struct Message: Encodable {
        var text: String
    }

    struct Location: Encodable {
        var id: Int?
        var physicalLocation: PhysicalLocation

        init(_ path: String, line: Int?) {
            // SARIF locations are URI references: spaces and the like must be escaped.
            let uri = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            physicalLocation = PhysicalLocation(artifactLocation: ArtifactLocation(uri: uri), region: line.map(Region.init))
        }
    }

    struct PhysicalLocation: Encodable {
        var artifactLocation: ArtifactLocation
        var region: Region?
    }

    struct ArtifactLocation: Encodable {
        var uri: String
    }

    struct Region: Encodable {
        var startLine: Int
    }
}
