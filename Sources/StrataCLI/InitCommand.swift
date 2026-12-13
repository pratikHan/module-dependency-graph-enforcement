import ArgumentParser
import Foundation
import StrataCore
import StrataRules

struct InitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "init",
        abstract: "Create a starter strata.yml from the project's module names."
    )

    @Argument(help: "The repository to create the config for.")
    var path = "."

    @Flag(help: "Replace an existing config file.")
    var force = false

    @Flag(name: .customLong("stdout"), help: "Print the config instead of writing strata.yml.")
    var printToStandardOutput = false

    func run() async throws {
        do {
            let project = try Project(path: path)
            let analysis = try await project.analyze(config: StrataConfig(), configFile: nil)
            let text = StarterConfig.generate(for: analysis.graph)

            if printToStandardOutput {
                print(text, terminator: "")
                return
            }
            let destination = project.root.appendingPathComponent(StrataConfig.fileNames[0])
            if FileManager.default.fileExists(atPath: destination.path) && !force {
                Output.error("\(destination.lastPathComponent) already exists. Use --force to replace it, or --stdout to print a suggestion.")
                throw Failure()
            }
            try text.write(to: destination, atomically: true, encoding: .utf8)
            print("Created \(destination.lastPathComponent). Review the groups and layers, then run `strata check`.")
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }
}
