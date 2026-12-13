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
        Exit codes: 0 when there are no errors, 1 when rules are broken, 2 when Strata \
        couldn't run (invalid config, unreadable project or manifest).
        """
    )

    @Argument(help: "The repository to check.")
    var path = "."

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    @Flag(help: "Fail on warnings too.")
    var strict = false

    @Flag(help: "Don't color the output.")
    var noColor = false

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, configWarnings) = try project.loadConfig(path: self.config)
            let extraction = try await project.extract(excluding: config.exclude)

            let (resolved, resolveDiagnostics) = ResolvedConfig.resolve(config, against: extraction.graph, file: configFile ?? "strata.yml")
            if resolveDiagnostics.contains(where: { $0.severity == .error }) {
                Output.printDiagnostics(resolveDiagnostics)
                throw Failure()
            }

            let result = RuleEngine.check(extraction.graph, against: resolved)
            let firstParty = extraction.graph.modules.filter(\.isFirstParty).map(\.name)
            let report = Report(
                result: result,
                diagnostics: configWarnings + extraction.diagnostics + resolveDiagnostics,
                configFile: configFile,
                moduleCount: firstParty.count,
                dependencyCount: firstParty.reduce(0) { $0 + extraction.graph.dependencies(of: $1).count }
            )
            print(TextReporter(useColor: Output.useColor(disabled: noColor)).render(report), terminator: "")

            if result.errorCount > 0 || (strict && result.warningCount > 0) {
                throw ExitCode(Exit.violations)
            }
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }
}
