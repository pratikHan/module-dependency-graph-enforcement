import ArgumentParser
import StrataCore

@main
struct StrataCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "strata",
        abstract: "Architecture rules for modular iOS apps, enforced in CI.",
        version: Strata.version,
        subcommands: [CheckCommand.self, BaselineCommand.self, InitCommand.self, GraphCommand.self, ExplainCommand.self, MetricsCommand.self, DiffCommand.self]
    )
}
