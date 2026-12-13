import Foundation

/// Runs a command found on `PATH` and captures its output.
package enum ProcessRunner {
    package struct Output: Sendable {
        package var status: Int32
        package var stdout: Data
        package var stderr: Data
    }

    /// Runs on a GCD thread rather than a Swift concurrency thread, because waiting for a
    /// child process blocks, and blocking the small cooperative thread pool would stall
    /// every other task.
    package static func run(_ command: String, _ arguments: [String]) async throws -> Output {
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
