import Foundation
import StrataCore

public enum ConfigLoader {
    /// The config file at the root of the repository, if there is one.
    public static func find(in root: URL) -> URL? {
        StrataConfig.fileNames
            .map { root.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Reads and parses a config file. Problems are returned as diagnostics, never thrown.
    public static func load(from url: URL) -> (config: StrataConfig?, diagnostics: [Diagnostic]) {
        let file = url.lastPathComponent
        guard let data = FileManager.default.contents(atPath: url.path) else {
            return (nil, [Diagnostic(.error, "Could not read the config file.", file: file)])
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return (nil, [Diagnostic(.error, "The config file is not valid UTF-8.", file: file)])
        }
        return ConfigParser.parse(text, file: file)
    }
}
