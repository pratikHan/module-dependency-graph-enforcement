import ArgumentParser
import Foundation
import StrataCore
import StrataRules

struct BaselineCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "baseline",
        abstract: "Record current violations, so `strata check` fails only on new ones.",
        discussion: """
        The first run records every current violation in strata-baseline.json. Commit it.

        Later runs only shrink the baseline: fixed violations are removed, and new ones \
        are not added unless you pass --include-new.
        """
    )

    @Argument(help: "The repository.")
    var path = "."

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    @Option(help: "Where to write the baseline. Defaults to strata-baseline.json in the repository.")
    var output: String?

    @Flag(help: "Also record violations that aren't in the existing baseline.")
    var includeNew = false

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, _) = try project.loadConfig(path: self.config)
            let analysis = try await project.analyze(config: config, configFile: configFile)
            let current = Baseline(violations: analysis.result.violations)

            let url = output.map { URL(fileURLWithPath: $0).standardizedFileURL }
                ?? project.root.appendingPathComponent(Baseline.fileName)
            let name = url.lastPathComponent

            guard FileManager.default.fileExists(atPath: url.path), !includeNew else {
                try write(current, to: url)
                print("Recorded \(count(current.entries.count)) in \(name). `strata check` now fails only on new ones.")
                return
            }

            let existing: Baseline
            do {
                existing = try Baseline.load(from: url)
            } catch {
                Output.error("\(error)")
                throw Failure()
            }
            // Only shrink: keep what's still there, drop what's fixed, don't add what's new.
            let kept = current.entries.filter { existing.keys.contains($0.key) }
            let notAdded = current.entries.filter { !existing.keys.contains($0.key) }
            let removed = existing.entries.count - kept.count
            try write(Baseline(entries: kept), to: url)

            print(removed == 0
                ? "\(name) is up to date: \(count(kept.count))."
                : "Removed \(count(removed)) that \(removed == 1 ? "is" : "are") fixed from \(name). \(count(kept.count)) \(kept.count == 1 ? "remains" : "remain").")
            if !notAdded.isEmpty {
                print("\n\(count(notAdded.count)) not in \(name) \(notAdded.count == 1 ? "was" : "were") not added. Fix \(notAdded.count == 1 ? "it" : "them"), or run `strata baseline --include-new` to accept \(notAdded.count == 1 ? "it" : "them"):")
                for entry in notAdded {
                    print("  \(entry.rule): " + [entry.from, entry.to].compactMap { $0 }.joined(separator: " → "))
                }
            }
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }

    private func write(_ baseline: Baseline, to url: URL) throws {
        do {
            try baseline.encoded().write(to: url, options: .atomic)
        } catch {
            Output.error("Couldn't write \(url.path): \(error.localizedDescription)")
            throw Failure()
        }
    }

    private func count(_ number: Int) -> String {
        "\(number) violation\(number == 1 ? "" : "s")"
    }
}
