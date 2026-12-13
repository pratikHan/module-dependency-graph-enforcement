/// A problem found while reading a project, such as a manifest that fails to load.
///
/// Extractors keep going after a problem and collect diagnostics, so one broken package
/// doesn't hide everything else. The CLI decides whether they fail the run.
public struct Diagnostic: Hashable, Sendable, Codable, CustomStringConvertible {
    public enum Severity: String, Hashable, Sendable, Codable {
        case error
        case warning
    }

    public var severity: Severity
    public var message: String
    /// File the problem is about, relative to the repository root.
    public var file: String?
    /// 1-based line in `file`, when known.
    public var line: Int?

    public init(_ severity: Severity, _ message: String, file: String? = nil, line: Int? = nil) {
        self.severity = severity
        self.message = message
        self.file = file
        self.line = line
    }

    /// `file:line: severity: message`, the format editors and CI logs recognize.
    public var description: String {
        let location = [file, line.map(String.init)].compactMap { $0 }.joined(separator: ":")
        return (location.isEmpty ? "" : location + ": ") + "\(severity.rawValue): \(message)"
    }
}
