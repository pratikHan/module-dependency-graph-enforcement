import ArgumentParser
import StrataCore

@main
struct StrataCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "strata",
        abstract: "Architecture rules for modular iOS apps, enforced in CI.",
        version: Strata.version
    )
}
