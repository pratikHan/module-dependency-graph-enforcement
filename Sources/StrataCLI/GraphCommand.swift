import ArgumentParser
import Foundation
import StrataCore
import StrataReporters
import StrataRules

struct GraphCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "graph",
        abstract: "Draw the module graph as an interactive HTML page, Graphviz DOT or Mermaid.",
        discussion: """
        Layers are colored, violations and cycles highlighted. External packages and system \
        frameworks are left out unless asked for. HTML goes to strata-graph.html unless \
        --output says otherwise; DOT and Mermaid go to standard output.
        """
    )

    enum Format: String, ExpressibleByArgument, CaseIterable {
        case html, dot, mermaid
    }

    @Argument(help: "The repository.")
    var path = "."

    @Option(help: "Output format: html, dot or mermaid.")
    var format: Format = .html

    @Option(help: "Where to write it. '-' for standard output.")
    var output: String?

    @Option(help: "Only show this module and its neighborhood.")
    var focus: String?

    @Option(help: "With --focus: how many steps of dependencies and dependents to show.")
    var depth = 2

    @Flag(help: "Include external packages.")
    var external = false

    @Flag(help: "Include system frameworks (UIKit, Foundation, …).")
    var system = false

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, _) = try project.loadConfig(path: self.config)
            let analysis = try await project.analyze(config: config, configFile: configFile)

            // External modules are collapsed by default (FR-5): they'd crowd out your own.
            var graph = analysis.graph.subgraph(modules: { module in
                switch module.origin {
                case .firstParty: true
                case .system: system
                case .externalPackage, .unknown: external
                }
            })
            var title = project.root.lastPathComponent
            if let focus {
                let module = try Project.module(focus, in: graph)
                graph = graph.neighborhood(of: module, depth: depth)
                title += " · \(module)"
            }

            let resolved = analysis.resolved
            let document = GraphDocument(
                title: title,
                graph: graph,
                layers: resolved.config.layers?.order ?? [],
                layerOfModule: Dictionary(uniqueKeysWithValues: graph.moduleNames.compactMap { name in resolved.layer(of: name).map { (name, $0) } }),
                groupsOfModule: Dictionary(uniqueKeysWithValues: graph.moduleNames.map { ($0, resolved.groups(of: $0)) }),
                violations: analysis.result.violations
            )
            let text = switch format {
            case .html: HTMLExporter().render(document)
            case .dot: DOTExporter().render(document)
            case .mermaid: MermaidExporter().render(document)
            }

            let destination = output ?? (format == .html ? "strata-graph.html" : "-")
            if destination == "-" {
                print(text, terminator: "")
            } else {
                do {
                    try text.write(to: URL(fileURLWithPath: destination), atomically: true, encoding: .utf8)
                } catch {
                    Output.error("Couldn't write \(destination): \(error.localizedDescription)")
                    throw Failure()
                }
                print("Wrote \(destination) (\(graph.modules.count) modules, \(graph.dependencies.count) dependencies).")
            }
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }
}
