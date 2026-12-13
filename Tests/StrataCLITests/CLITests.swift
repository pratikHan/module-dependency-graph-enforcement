import Foundation
import StrataTestSupport
import Testing

/// Runs the real `strata` binary, the way CI would.
struct CLI {
    struct Result {
        var status: Int32
        var stdout: String
        var stderr: String
    }

    static let binary: URL = {
        if let override = ProcessInfo.processInfo.environment["STRATA_BINARY"] {
            return URL(fileURLWithPath: override)
        }
        // Tests/Fixtures → package root → .build/debug/strata
        return Fixtures.root.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/debug/strata")
    }()

    static func run(_ arguments: String..., in workingDirectory: URL? = nil) throws -> Result {
        try run(arguments, in: workingDirectory)
    }

    /// `extraEnvironment` is added to this process's environment.
    static func run(_ arguments: [String], in workingDirectory: URL? = nil, extraEnvironment: [String: String] = [:]) throws -> Result {
        // Files instead of pipes: no buffer can fill up, so no deadlock to worry about.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("strata-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("out"), err = directory.appendingPathComponent("err")
        _ = FileManager.default.createFile(atPath: out.path, contents: nil)
        _ = FileManager.default.createFile(atPath: err.path, contents: nil)

        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = ProcessInfo.processInfo.environment.merging(extraEnvironment) { _, new in new }
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        try process.run()
        process.waitUntilExit()
        return Result(
            status: process.terminationStatus,
            stdout: try String(contentsOf: out, encoding: .utf8),
            stderr: try String(contentsOf: err, encoding: .utf8)
        )
    }
}

func temporaryFile(_ contents: String, name: String = "strata.yml") throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("strata-cli-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(name)
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
}

@Suite struct CheckCommandTests {
    @Test func cleanProjectExitsZero() throws {
        let result = try CLI.run("check", Fixtures.url("spm-layered").path)
        #expect(result.status == 0)
        #expect(result.stdout == "✓ No violations in 9 modules (13 dependencies).\n")
        #expect(result.stderr == "")
    }

    @Test func violationsExitOneWithFileAndLine() throws {
        let result = try CLI.run("check", Fixtures.url("spm-implicit-imports").path)
        #expect(result.status == 1)
        #expect(result.stdout.contains("""
          CheckoutFeature → Networking
            'CheckoutFeature' imports 'Networking' but doesn't declare it as a dependency.
            Sources/CheckoutFeature/Checkout.swift:2
        """))
        #expect(result.stdout.contains("CheckoutFeature → Analytics"))
        #expect(result.stdout.hasSuffix("✗ 1 error, 1 warning in 7 modules (12 dependencies).\n"))
        #expect(!result.stdout.contains("\u{1B}["), "no colors when output isn't a terminal")
    }

    @Test func xcodeScriptSandboxingIsExplainedNotMisread() throws {
        // In a sandboxed Xcode Run Script phase Strata can't read the project. It must say
        // why and fail, not report on whatever it could read.
        let result = try CLI.run(["check", Fixtures.url("spm-layered").path], extraEnvironment: ["ENABLE_USER_SCRIPT_SANDBOXING": "YES"])
        #expect(result.status == 2)
        #expect(result.stdout == "")
        #expect(result.stderr.hasPrefix("error: Xcode's User Script Sandboxing stops Strata from reading the project."))
        #expect(result.stderr.contains("ENABLE_USER_SCRIPT_SANDBOXING = NO"))

        let off = try CLI.run(["check", Fixtures.url("spm-layered").path], extraEnvironment: ["ENABLE_USER_SCRIPT_SANDBOXING": "NO"])
        #expect(off.status == 0)
    }

    @Test func cyclesExitOne() throws {
        let result = try CLI.run("check", Fixtures.url("spm-import-cycle").path)
        #expect(result.status == 1)
        #expect(result.stdout.contains("Core → Utilities → Core"))
        #expect(result.stdout.contains("OrdersFeature → PaymentsFeature → OrdersFeature"))
    }

    @Test func strictTurnsWarningsIntoFailures() throws {
        let config = try temporaryFile("rules:\n  - no_implicit_dependencies: off\n")
        let path = Fixtures.url("spm-implicit-imports").path
        #expect(try CLI.run("check", path, "--config", config.path).status == 0)
        #expect(try CLI.run("check", path, "--config", config.path, "--strict").status == 1)
    }

    @Test func invalidConfigExitsTwoWithTheLine() throws {
        let config = try temporaryFile("groups:\n  features: \"*Feature\"\nrules:\n  - id: r\n    from: featurs\n    deny: features\n")
        let result = try CLI.run("check", Fixtures.url("spm-layered").path, "--config", config.path)
        #expect(result.status == 2)
        #expect(result.stdout == "")
        #expect(result.stderr == "strata.yml:5: error: Unknown group 'featurs' in 'from' of rule 'r'. Did you mean 'features'?\n")
    }

    @Test func missingDirectoryExitsTwo() throws {
        let result = try CLI.run("check", "/does/not/exist")
        #expect(result.status == 2)
        #expect(result.stderr == "error: Not a directory: /does/not/exist\n")
    }

    @Test func excludeKeepsPathsOutOfTheGraph() throws {
        // All fixtures together have duplicate module names and violations; excluding
        // every fixture but spm-layered leaves a clean project.
        let config = try temporaryFile(
            "exclude: [spm-implicit-imports, spm-import-cycle, spm-multi-package, xcode-app, xcode-app-xcproj, mixed-xcode-spm, xcode-multi-project]\n"
        )
        let result = try CLI.run("check", Fixtures.root.path, "--config", config.path)
        #expect(result.status == 0)
        #expect(result.stdout == "✓ No violations in 9 modules (13 dependencies).\n")
    }
}

@Suite struct InitCommandTests {
    @Test func writesAStarterConfigThatCheckAccepts() throws {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("strata-init-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: Fixtures.url("spm-multi-package"), to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }

        let first = try CLI.run("init", copy.path)
        #expect(first.status == 0)
        #expect(first.stdout == "Created strata.yml. Review the groups and layers, then run `strata check`.\n")
        let written = try String(contentsOf: copy.appendingPathComponent("strata.yml"), encoding: .utf8)
        #expect(written.contains("features: [\"*Feature\"]"))

        let check = try CLI.run("check", copy.path)
        #expect(check.status == 0, "\(check.stdout)\(check.stderr)")

        let again = try CLI.run("init", copy.path)
        #expect(again.status == 2)
        #expect(again.stderr.contains("strata.yml already exists"))
        #expect(try CLI.run("init", copy.path, "--force").status == 0)
    }

    @Test func stdoutPrintsWithoutWriting() throws {
        let result = try CLI.run("init", "--stdout", Fixtures.url("spm-layered").path)
        #expect(result.status == 0)
        #expect(result.stdout.hasPrefix("# Architecture rules for this repository"))
    }
}

@Test func version() throws {
    #expect(try CLI.run("--version").stdout == "0.1.0-dev\n")
}
