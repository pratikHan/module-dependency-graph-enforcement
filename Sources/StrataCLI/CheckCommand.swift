import ArgumentParser
import Foundation
import StrataCore
import StrataReporters
import StrataRules

struct CheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Check the module graph against strata.yml.",
        discussion: """
        If strata-baseline.json exists, violations recorded in it are hidden and only new \
        ones count. With --since, so are violations that already existed at the merge base \
        with that git ref.

        Exit codes: 0 when there are no (new) errors, 1 when rules are broken, 2 when \
        Strata couldn't run (invalid config, unreadable project or manifest, bad git ref).
        """
    )

    @Argument(help: "The repository to check.")
    var path = "."

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    @Option(help: "The baseline file. Defaults to strata-baseline.json in the repository, if it exists.")
    var baseline: String?

    @Flag(help: "Ignore the baseline and report every violation.")
    var noBaseline = false

    @Option(help: "Only report violations that are new since the merge base with this git ref, e.g. main.")
    var since: String?

    @Option(help: "Output format: text, json, sarif, junit, github or xcode.")
    var format: ReportFormat = .text

    @Option(
        name: .customLong("report"),
        help: ArgumentHelp("Also write a report to a file, as FORMAT=PATH. Repeatable.", valueName: "format=path")
    )
    var reports: [ReportDestination] = []

    @Flag(help: "Fail on warnings too.")
    var strict = false

    @Flag(help: "Don't color the output.")
    var noColor = false

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, configWarnings) = try project.loadConfig(path: self.config)
            let analysis = try await project.analyze(config: config, configFile: configFile)

            var violations = analysis.result.violations
            var comparisons: [Report.Comparison] = []
            var notes: [Diagnostic] = []

            if !noBaseline, let (baselineURL, baseline) = try loadBaseline(project) {
                let comparison = ViolationComparison(violations, knownKeys: baseline.keys)
                violations = comparison.new
                comparisons.append(Report.Comparison(
                    source: .baseline(file: baselineURL.lastPathComponent),
                    hiddenCount: comparison.known.count,
                    fixed: baseline.entries.filter { comparison.fixedKeys.contains($0.key) }
                ))
            }

            if let since {
                let (snapshot, commit) = try await snapshot(project, at: since)
                defer { try? FileManager.default.removeItem(at: snapshot) }
                let old = try await Analysis.run(
                    root: snapshot.appendingPathComponent("tree"), config: config, configFile: configFile
                )
                if old.errors.isEmpty {
                    if !old.graph.modules.contains(where: \.isFirstParty) {
                        notes.append(Diagnostic(.warning, "There were no Swift packages here at \(since) (\(commit)), so every violation counts as new."))
                    }
                    let comparison = ViolationComparison(violations, knownKeys: Set(old.result.violations.map(\.key)))
                    violations = comparison.new
                    comparisons.append(Report.Comparison(source: .since(ref: since, commit: commit), hiddenCount: comparison.known.count))
                } else {
                    // Without a reliable picture of the old version, everything counts as new.
                    notes.append(Diagnostic(.warning, "Couldn't analyze \(since) (\(commit)), so every violation is shown: \(old.errors[0].message)"))
                }
            }

            let result = CheckResult(
                violations: violations,
                exempted: analysis.result.exempted,
                unusedExceptions: analysis.result.unusedExceptions
            )
            let scope = Project.scope(of: analysis.graph)
            let report = Report(
                result: result,
                diagnostics: configWarnings + analysis.warnings + notes,
                configFile: configFile,
                moduleCount: scope.modules,
                dependencyCount: scope.dependencies,
                comparisons: comparisons,
                rules: config.activeRules,
                manifests: analysis.manifests,
                repositoryPathPrefix: await repositoryPathPrefix(of: project.root),
                rootDirectory: project.root.path
            )
            for destination in reports {
                try write(destination.format.reporter().render(report), to: destination.path)
            }
            print(format.reporter(useColor: Output.useColor(disabled: noColor)).render(report), terminator: "")

            if result.errorCount > 0 || (strict && result.warningCount > 0) {
                throw ExitCode(Exit.violations)
            }
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }

    /// The baseline given with --baseline (which must exist), or the default one if present.
    private func loadBaseline(_ project: Project) throws -> (URL, Baseline)? {
        let url: URL
        if let baseline {
            url = URL(fileURLWithPath: baseline).standardizedFileURL
        } else {
            url = project.root.appendingPathComponent(Baseline.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        }
        do {
            return (url, try Baseline.load(from: url))
        } catch let error as BaselineError {
            Output.error(error.description)
            throw Failure()
        } catch {
            Output.error("Couldn't read \(url.path): \(error.localizedDescription)")
            throw Failure()
        }
    }

    /// GitHub wants paths relative to the repository. Outside a git repository, the
    /// project root is the best guess.
    private func repositoryPathPrefix(of root: URL) async -> String {
        guard format == .sarif || format == .github || format == .junit
            || reports.contains(where: { [.sarif, .github, .junit].contains($0.format) })
        else { return "" }
        return (try? await Git.run(["rev-parse", "--show-prefix"], in: root)) ?? ""
    }

    private func write(_ text: String, to path: String) throws {
        do {
            try text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        } catch {
            Output.error("Couldn't write \(path): \(error.localizedDescription)")
            throw Failure()
        }
    }

    private func snapshot(_ project: Project, at ref: String) async throws -> (URL, String) {
        do {
            return try await Git.snapshot(of: project.root, at: ref)
        } catch {
            Output.error("--since \(ref): \(error)")
            throw Failure()
        }
    }
}
