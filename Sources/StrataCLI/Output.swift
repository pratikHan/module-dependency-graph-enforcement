import Foundation
import StrataCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum Output {
    /// Colors only for a terminal, and never when NO_COLOR is set (https://no-color.org).
    static func useColor(disabled: Bool) -> Bool {
        !disabled && isatty(STDOUT_FILENO) != 0 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
    }

    static func error(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    }

    static func printDiagnostics(_ diagnostics: [Diagnostic]) {
        let text = diagnostics.map(\.description).joined(separator: "\n")
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
