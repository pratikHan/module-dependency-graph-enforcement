import Foundation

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

        let output = try await ProcessRunner.run(
            swiftExecutable,
            ["package", "--package-path", packageDirectory.path, "--scratch-path", scratch.path, "dump-package"]
        )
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

/// Runs a command found on `PATH` and captures its output.
enum ProcessRunner {
    struct Output: Sendable {
        var status: Int32
        var stdout: Data
        var stderr: Data
    }

    /// Runs on a GCD thread rather than a Swift concurrency thread, because waiting for a
    /// child process blocks, and blocking the small cooperative thread pool would stall
    /// every other task.
    static func run(_ command: String, _ arguments: [String]) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try runBlocking(command, arguments) })
            }
        }
    }

    private static func runBlocking(_ command: String, _ arguments: [String]) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice
        try process.run()

        // Read both pipes at the same time. If we read one to the end first and the child
        // fills the other pipe's buffer (~64 KB), both sides wait on each other forever.
        let stderrData = DataBox()
        let stderrHandle = stderr.fileHandleForReading
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            stderrData.data = stderrHandle.readDataToEndOfFile()
        }
        let stdoutData = stdout.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()

        return Output(status: process.terminationStatus, stdout: stdoutData, stderr: stderrData.data)
    }

    /// Written by exactly one thread, then read after `group.wait()`.
    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }
}
