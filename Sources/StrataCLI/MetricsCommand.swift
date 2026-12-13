import ArgumentParser
import StrataCore
import StrataReporters

extension MetricsReporter.Format: ExpressibleByArgument {}
extension MetricsReporter.SortKey: ExpressibleByArgument {}

struct MetricsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "metrics",
        abstract: "Show coupling metrics for every module.",
        discussion: """
        Fan-in, fan-out, instability, depth, transitive dependencies and rebuild impact \
        ("changing this rebuilds N modules"), plus the longest dependency chain, cycles and \
        hubs. Measured like `limits`: without system frameworks and test targets.
        """
    )

    @Argument(help: "The repository.")
    var path = "."

    @Option(help: "Sort by name, fan-in, fan-out, instability, depth, transitive or impact (largest first).")
    var sort: MetricsReporter.SortKey = .name

    @Option(help: "Output format: text, json or csv.")
    var format: MetricsReporter.Format = .text

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, _) = try project.loadConfig(path: self.config)
            let analysis = try await project.analyze(config: config, configFile: configFile)
            let measured = analysis.graph.subgraph(modules: { $0.origin != .system && $0.kind != .test })
            let reporter = MetricsReporter()
            print(reporter.render(reporter.summarize(measured, sort: sort), format: format), terminator: "")
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }
}
