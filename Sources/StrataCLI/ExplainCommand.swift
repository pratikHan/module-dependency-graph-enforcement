import ArgumentParser
import StrataCore
import StrataReporters

struct ExplainCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "explain",
        abstract: "Show every way one module depends on another.",
        discussion: "Answers \"why does SearchFeature pull in Persistence?\": each path, and how each step is declared or imported."
    )

    @Argument(help: "The module that depends.")
    var from: String

    @Argument(help: "The module depended on.")
    var to: String

    @Argument(help: "The repository.")
    var path = "."

    @Option(help: "Show at most this many paths.")
    var limit = 20

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, _) = try project.loadConfig(path: self.config)
            let analysis = try await project.analyze(config: config, configFile: configFile)
            let from = try Project.module(self.from, in: analysis.graph)
            let to = try Project.module(self.to, in: analysis.graph)
            print(ExplainReporter().render(from: from, to: to, in: analysis.graph, limit: limit, violations: analysis.result.violations), terminator: "")
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }
}
