import ArgumentParser
import StrataReporters

extension ReportFormat: ExpressibleByArgument {}

/// `--report sarif=strata.sarif`: a format and the file to write it to.
struct ReportDestination: ExpressibleByArgument {
    var format: ReportFormat
    var path: String

    init?(argument: String) {
        guard let separator = argument.firstIndex(of: "="),
              let format = ReportFormat(rawValue: String(argument[..<separator])),
              argument.index(after: separator) < argument.endIndex
        else { return nil }
        self.format = format
        self.path = String(argument[argument.index(after: separator)...])
    }

    static var defaultCompletionKind: CompletionKind { .file() }
}
