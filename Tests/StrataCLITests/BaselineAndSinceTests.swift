import Foundation
import StrataTestSupport
import Testing

/// A temporary copy of a fixture, deleted when the test ends.
final class Workspace {
    let root: URL

    init(fixture: String, into subdirectory: String? = nil) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("strata-ws-\(UUID().uuidString)")
        root = base
        let destination = subdirectory.map { base.appendingPathComponent($0) } ?? base
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Fixtures.url(fixture), to: destination)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    func append(_ text: String, to path: String) throws {
        let handle = try FileHandle(forWritingTo: url(path))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: url(path), encoding: .utf8)
    }

    @discardableResult
    func git(_ arguments: String...) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git", "-C", root.path, "-c", "user.name=Strata Tests", "-c", "user.email=tests@example.com"] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
        return String(decoding: output, as: UTF8.self)
    }

    /// A repository with everything committed on `main`, and a `feature` branch checked out.
    func makeRepository() throws {
        try git("init", "-q", "-b", "main")
        try git("add", "-A")
        try git("commit", "-q", "-m", "Initial")
        try git("checkout", "-q", "-b", "feature")
    }
}

@Suite struct BaselineCommandTests {
    @Test func theBaselineWorkflow() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports")
        let path = workspace.root.path

        // 1. Record today's violations.
        let record = try CLI.run("baseline", path)
        #expect(record.status == 0)
        #expect(record.stdout == "Recorded 2 violations in strata-baseline.json. `strata check` now fails only on new ones.\n")
        #expect(try workspace.read("strata-baseline.json").contains(#""key" : "no_implicit_dependencies CheckoutFeature -> Networking""#))

        // 2. Nothing new: the check passes, and says what it hid.
        let clean = try CLI.run("check", path)
        #expect(clean.status == 0)
        #expect(clean.stdout.contains("2 violations already recorded in strata-baseline.json are hidden."))
        #expect(clean.stdout.hasSuffix("✓ No new violations in 7 modules (12 dependencies).\n"))
        #expect(try CLI.run("check", path, "--no-baseline").status == 1)

        // 3. A new violation fails; a fixed one is reported.
        try workspace.append("import Persistence\n", to: "Sources/CheckoutInterface/CheckoutRequest.swift")
        try workspace.append("import Analytics\n", to: "Sources/CheckoutFeature/Checkout.swift")
        let changed = try CLI.run("check", path)
        #expect(changed.status == 1)
        #expect(changed.stdout.contains("CheckoutInterface → Persistence"))
        #expect(!changed.stdout.contains("CheckoutFeature → Networking"), "known violations stay hidden")
        #expect(changed.stdout.contains("""
        1 violation recorded in strata-baseline.json is fixed. Run `strata baseline` to remove it:
          no_unused_dependencies: CheckoutFeature → Analytics
        """))

        // 4. Updating only shrinks the baseline.
        let update = try CLI.run("baseline", path)
        #expect(update.status == 0)
        #expect(update.stdout == """
        Removed 1 violation that is fixed from strata-baseline.json. 1 violation remains.

        1 violation not in strata-baseline.json was not added. Fix it, or run `strata baseline --include-new` to accept it:
          no_implicit_dependencies: CheckoutInterface → Persistence

        """)
        #expect(try CLI.run("check", path).status == 1, "the new violation still fails")

        // 5. Accepting new violations on purpose.
        #expect(try CLI.run("baseline", path, "--include-new").status == 0)
        #expect(try CLI.run("check", path).status == 0)
        #expect(try CLI.run("baseline", path).stdout == "strata-baseline.json is up to date: 2 violations.\n")
    }

    @Test func badBaselineFilesExitTwo() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        try "{ not json".write(to: workspace.url("strata-baseline.json"), atomically: true, encoding: .utf8)
        let corrupt = try CLI.run("check", workspace.root.path)
        #expect(corrupt.status == 2)
        #expect(corrupt.stderr == "error: strata-baseline.json is not a valid baseline file. Delete it and run `strata baseline` to recreate it.\n")

        let missing = try CLI.run("check", workspace.root.path, "--baseline", workspace.url("nope.json").path)
        #expect(missing.status == 2)
    }
}

@Suite struct SinceTests {
    @Test func onlyViolationsNewSinceTheMergeBaseCount() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports")
        try workspace.makeRepository()
        let path = workspace.root.path

        // The fixture's own violations already exist on main, so they're hidden.
        let unchanged = try CLI.run("check", path, "--since", "main")
        #expect(unchanged.status == 0)
        #expect(unchanged.stdout.contains("Compared with main ("))
        #expect(unchanged.stdout.contains("): 2 violations that already existed there are hidden."))

        // Uncommitted work counts: the working tree is compared with the merge base.
        let statusBefore = try workspace.git("status", "--porcelain")
        try workspace.append("import Networking\n", to: "Sources/Analytics/Analytics.swift")
        let changed = try CLI.run("check", path, "--since", "main")
        #expect(changed.status == 1)
        #expect(changed.stdout.contains("""
          Analytics → Networking
            'Analytics' imports 'Networking' but doesn't declare it as a dependency.
            Sources/Analytics/Analytics.swift:4
        """))
        #expect(!changed.stdout.contains("CheckoutFeature → Networking"))
        #expect(changed.stdout.hasSuffix("✗ 1 new error in 7 modules (13 dependencies).\n"))

        // The repository itself is untouched: only the file we edited shows as modified.
        #expect(try workspace.git("status", "--porcelain") == statusBefore + " M Sources/Analytics/Analytics.swift\n")
    }

    @Test func violationsAddedOnMainAfterBranchingDontCountAgainstTheBranch() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        try workspace.makeRepository()
        // main moves on and gains an implicit import after `feature` branched off.
        try workspace.git("checkout", "-q", "main")
        try workspace.append("import Domain\n", to: "Sources/App/App.swift")
        try workspace.git("commit", "-q", "-am", "main adds a violation")
        try workspace.git("checkout", "-q", "feature")
        try workspace.git("merge", "-q", "main")

        // Compared with the merge base (now main's tip), the violation isn't the branch's.
        #expect(try CLI.run("check", workspace.root.path, "--since", "main").status == 0)
        // Compared with the first commit, it is new.
        #expect(try CLI.run("check", workspace.root.path, "--since", "HEAD~1").status == 1)
    }

    @Test func projectInASubdirectoryOfTheRepository() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports", into: "ios/app")
        try workspace.makeRepository()
        try workspace.append("import Networking\n", to: "ios/app/Sources/Analytics/Analytics.swift")
        let result = try CLI.run("check", workspace.url("ios/app").path, "--since", "main")
        #expect(result.status == 1)
        #expect(result.stdout.contains("): 2 violations that already existed there are hidden."))
        #expect(result.stdout.contains("Analytics → Networking"))
    }

    @Test func anUnreadableOldVersionShowsEverythingWithAWarning() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports")
        let manifest = try workspace.read("Package.swift")
        try "this is not a manifest".write(to: workspace.url("Package.swift"), atomically: true, encoding: .utf8)
        try workspace.makeRepository()
        try manifest.write(to: workspace.url("Package.swift"), atomically: true, encoding: .utf8)

        let result = try CLI.run("check", workspace.root.path, "--since", "main")
        #expect(result.status == 1)
        #expect(result.stdout.contains("warning: Couldn't analyze main ("))
        #expect(result.stdout.contains("CheckoutFeature → Networking"), "everything counts as new")
    }

    @Test func aProjectThatDidntExistAtTheRefIsAllNewAndSaysSo() throws {
        let workspace = try Workspace(fixture: "spm-implicit-imports", into: "app")
        try "".write(to: workspace.url("README.md"), atomically: true, encoding: .utf8)
        try workspace.git("init", "-q", "-b", "main")
        try workspace.git("add", "README.md")
        try workspace.git("commit", "-q", "-m", "Before the app existed")
        let result = try CLI.run("check", workspace.url("app").path, "--since", "main")
        #expect(result.status == 1)
        #expect(result.stdout.contains("warning: There were no Swift packages here at main ("))
        #expect(result.stdout.contains("): 0 violations that already existed there are hidden."))
    }

    @Test func gitProblemsExitTwo() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        let notARepository = try CLI.run("check", workspace.root.path, "--since", "main")
        #expect(notARepository.status == 2)
        #expect(notARepository.stderr.hasPrefix("error: --since main: fatal: not a git repository"))

        try workspace.makeRepository()
        let badRef = try CLI.run("check", workspace.root.path, "--since", "nope")
        #expect(badRef.status == 2)
        #expect(badRef.stderr == "error: --since nope: 'nope' isn't a commit in this repository.\n")
    }
}
