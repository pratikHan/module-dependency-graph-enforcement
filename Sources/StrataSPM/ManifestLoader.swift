import Foundation
import StrataCore

/// Reads the manifest of one package. Tests substitute an in-memory implementation.
public protocol ManifestLoading: Sendable {
    func loadManifest(packageDirectory: URL) async throws -> PackageManifest
}

public struct ManifestLoadingError: Error, CustomStringConvertible {
    public let packageDirectory: URL
    public let message: String

    public var description: String { message }
}

/// Loads manifests with `swift package dump-package`.
///
/// `dump-package` only evaluates `Package.swift`: it doesn't fetch dependencies or check
/// the source layout, and, unlike `swift package describe`, it records which package each
/// product dependency comes from.
///
/// SwiftPM still creates a `.build` directory in the package for its own bookkeeping, so
/// every load points `--scratch-path` at a throwaway directory instead. Strata never
/// writes into the project (NFR-4).
public struct SwiftPMManifestLoader: ManifestLoading {
    public var swiftExecutable: String

    public init(swiftExecutable: String = "swift") {
        self.swiftExecutable = swiftExecutable
    }

    public func loadManifest(packageDirectory: URL) async throws -> PackageManifest {
        // One scratch directory per load: SwiftPM locks it, so sharing one would make
        // parallel loads wait for each other.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("strata-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }

        var arguments = ["package", "--package-path", packageDirectory.path, "--scratch-path", scratch.path]
        // Inside the SwiftPM plugin, SwiftPM's manifest sandbox can't start: sandboxes don't
        // nest. The plugin's own sandbox still contains the whole process.
        if ProcessInfo.processInfo.environment["STRATA_IN_PLUGIN"] != nil {
            arguments.append("--disable-sandbox")
        }
        let output = try await ProcessRunner.run(swiftExecutable, arguments + ["dump-package"])
        guard output.status == 0 else {
            // SwiftPM prints the full compiler command line next to manifest errors; drop it.
            let message = String(decoding: output.stderr, as: UTF8.self)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.contains("(compiled with: [") && !$0.hasPrefix("error: invalid manifests at") }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ManifestLoadingError(packageDirectory: packageDirectory, message: message.isEmpty ? "dump-package failed" : message)
        }
        do {
            return try JSONDecoder().decode(PackageManifest.self, from: output.stdout)
        } catch {
            throw ManifestLoadingError(packageDirectory: packageDirectory, message: "Unexpected dump-package output: \(error)")
        }
    }
}
