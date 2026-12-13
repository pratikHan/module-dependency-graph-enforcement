import ArgumentParser
import Foundation
import StrataCore
import StrataReporters

extension DiffReporter.Format: ExpressibleByArgument {}

struct DiffCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "diff",
        abstract: "Show how the module graph changed between two git refs.",
        discussion: """
        Ranges work like git diff:
          A..B    the graph at A compared with the graph at B
          A...B   from where B branched off A (their merge base) to B: what a pull request changes
          A       the graph at A compared with the working tree

        --format markdown is ready to post as a pull-request comment.
        """
    )

    @Argument(help: "A..B, A...B or A.")
    var range: String

    @Argument(help: "The repository.")
    var path = "."

    @Option(help: "Output format: text, markdown or json.")
    var format: DiffReporter.Format = .text

    @Option(help: "The config file. Defaults to strata.yml in the repository.")
    var config: String?

    func run() async throws {
        do {
            let project = try Project(path: path)
            let (config, configFile, _) = try project.loadConfig(path: self.config)

            let (oldRef, newRef, mergeBase) = Self.parse(range)
            var temporary: [URL] = []
            defer { temporary.forEach { try? FileManager.default.removeItem(at: $0) } }

            func graph(at ref: String?, label: String) async throws -> (ModuleGraph, String) {
                guard let ref else {
                    let analysis = try await project.analyze(config: config, configFile: configFile)
                    return (analysis.graph, label)
                }
                let (directory, commit) = try await snapshot(project, ref: ref)
                temporary.append(directory)
                let analysis = try await Analysis.run(root: directory.appendingPathComponent("tree"), config: config, configFile: configFile)
                if let error = analysis.errors.first {
                    Output.error("Couldn't analyze \(ref) (\(commit)): \(error.message)")
                    throw Failure()
                }
                return (analysis.graph, "\(label) (\(commit))")
            }

            let old: (ModuleGraph, String)
            do {
                let base = mergeBase ? try await Git.mergeBase(oldRef, newRef ?? "HEAD", in: project.root) : oldRef
                old = try await graph(at: base, label: mergeBase ? "the merge base of \(oldRef) and \(newRef ?? "HEAD")" : oldRef)
            } catch let error as Git.Error {
                Output.error("\(range): \(error)")
                throw Failure()
            }
            let new = try await graph(at: newRef, label: newRef ?? "the working tree")

            // System frameworks would only add noise to a picture of the architecture.
            let withoutSystem = { (graph: ModuleGraph) in graph.subgraph(modules: { $0.origin != .system }) }
            let diff = GraphDiff(from: withoutSystem(old.0), to: withoutSystem(new.0))
            print(DiffReporter().render(diff, old: old.1, new: new.1, format: format), terminator: "")
        } catch is Failure {
            throw ExitCode(Exit.failure)
        }
    }

    /// "A...B" → (A, B, merge base); "A..B" → (A, B); "A" → (A, working tree).
    static func parse(_ range: String) -> (old: String, new: String?, mergeBase: Bool) {
        if let r = range.range(of: "...") {
            let new = String(range[r.upperBound...])
            return (String(range[..<r.lowerBound]), new.isEmpty ? "HEAD" : new, true)
        }
        if let r = range.range(of: "..") {
            let new = String(range[r.upperBound...])
            return (String(range[..<r.lowerBound]), new.isEmpty ? "HEAD" : new, false)
        }
        return (range, nil, false)
    }

    private func snapshot(_ project: Project, ref: String) async throws -> (URL, String) {
        do {
            return try await Git.snapshot(of: project.root, commit: ref)
        } catch {
            Output.error("\(range): \(error)")
            throw Failure()
        }
    }
}
