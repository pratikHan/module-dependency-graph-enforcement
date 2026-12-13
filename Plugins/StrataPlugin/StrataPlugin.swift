import Foundation
import PackagePlugin

/// Runs Strata from SwiftPM (`swift package strata check`) or Xcode (the project's context
/// menu). Arguments are passed to `strata`; with none, it runs `check`.
///
/// `check` reports through the host's own diagnostics, so in Xcode violations appear in
/// the Issue navigator, linked to the offending line.
@main
struct StrataPlugin: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        try run(try context.tool(named: "StrataCLI").url, in: context.package.directoryURL, arguments: arguments)
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension StrataPlugin: XcodeCommandPlugin {
    func performCommand(context: XcodePluginContext, arguments: [String]) throws {
        try run(try context.tool(named: "StrataCLI").url, in: context.xcodeProject.directoryURL, arguments: arguments)
    }
}
#endif

struct StrataFailed: Error, CustomStringConvertible {
    let status: Int32
    /// Set for commands that write files, which the plugin sandbox doesn't allow.
    let writingCommand: String?

    var description: String {
        if status == 1 { return "Strata found violations." }
        var text = "Strata couldn't run (exit code \(status))."
        if let writingCommand {
            text += " `strata \(writingCommand)` writes files, which plugins can't do without permission:"
                + " run it with the strata command-line tool, or as `swift package --disable-sandbox strata \(writingCommand)`."
        }
        return text
    }
}

extension StrataPlugin {
    func run(_ tool: URL, in directory: URL, arguments: [String]) throws {
        var arguments = arguments.isEmpty ? ["check"] : arguments
        // The plugin has no permission to write into the package: declaring one would make
        // SwiftPM ask for it on every run, even for a read-only `check`. Commands that write
        // files then fail in the sandbox, and the error explains the way around it.
        let writes = ["init", "baseline", "graph"].contains(arguments[0])
        // Plain `check` output becomes real diagnostics; any other format is passed through as is.
        let asDiagnostics = arguments.first == "check" && !arguments.contains("--format")
        if asDiagnostics {
            arguments += ["--format", "xcode"]
        }

        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        // Plugins run in a sandbox, and SwiftPM's own manifest sandbox can't nest inside it.
        environment["STRATA_IN_PLUGIN"] = "1"
        process.environment = environment

        let output = Pipe()
        if asDiagnostics {
            process.standardOutput = output
        }
        try process.run()
        let data = asDiagnostics ? output.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()

        if asDiagnostics {
            report(String(decoding: data, as: UTF8.self))
        }
        if process.terminationStatus != 0 {
            throw StrataFailed(status: process.terminationStatus, writingCommand: writes ? arguments[0] : nil)
        }
    }

    /// `path:line: severity: message` → a diagnostic on that file and line. Other lines
    /// (the summary) are printed.
    func report(_ output: String) {
        for line in output.split(separator: "\n").map(String.init) {
            guard let diagnostic = Self.parse(line) else {
                print(line)
                continue
            }
            switch diagnostic.severity {
            case "error": Diagnostics.error(diagnostic.message, file: diagnostic.file, line: diagnostic.line)
            default: Diagnostics.warning(diagnostic.message, file: diagnostic.file, line: diagnostic.line)
            }
        }
    }

    static func parse(_ line: String) -> (file: String?, line: Int?, severity: String, message: String)? {
        for severity in ["error", "warning"] {
            guard let range = line.range(of: " \(severity): ") ?? (line.hasPrefix("\(severity): ") ? line.range(of: "\(severity): ") : nil) else {
                continue
            }
            let location = line[..<range.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            let message = String(line[range.upperBound...])
            guard !location.isEmpty else { return (nil, nil, severity, message) }
            let parts = location.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count >= 2, let number = Int(parts.last!) {
                return (parts.dropLast().joined(separator: ":"), number, severity, message)
            }
            return (location, nil, severity, message)
        }
        return nil
    }
}
