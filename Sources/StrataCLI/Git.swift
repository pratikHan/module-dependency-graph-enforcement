import Foundation
import StrataCore

/// The little bit of git that `--since` needs.
enum Git {
    struct Error: Swift.Error, CustomStringConvertible {
        let description: String
    }

    static func run(_ arguments: [String], in directory: URL) async throws -> String {
        let output = try await ProcessRunner.run("git", ["-C", directory.path] + arguments)
        guard output.status == 0 else {
            let message = String(decoding: output.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Error(description: message.isEmpty ? "git \(arguments.joined(separator: " ")) failed." : message)
        }
        return String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts the project as it was at the merge base of `ref` and HEAD into a new
    /// temporary directory (the caller deletes it).
    ///
    /// The merge base, not `ref` itself: on a branch, it's the commit the branch started
    /// from, so violations added to `ref` since then aren't mistaken for this branch's.
    static func snapshot(of root: URL, at ref: String) async throws -> (directory: URL, commit: String) {
        let base = try await mergeBase(ref, "HEAD", in: root)
        return try await snapshot(of: root, commit: base)
    }

    /// The full commit hash `ref` names, or a readable error.
    static func commit(_ ref: String, in root: URL) async throws -> String {
        do {
            return try await run(["rev-parse", "--verify", "--quiet", "\(ref)^{commit}"], in: root)
        } catch let error as Error where error.description.contains("not a git repository") {
            throw error  // git's own message says it best
        } catch {
            throw Error(description: "'\(ref)' isn't a commit in this repository.")
        }
    }

    static func mergeBase(_ a: String, _ b: String, in root: URL) async throws -> String {
        _ = try await commit(a, in: root)
        _ = try await commit(b, in: root)
        return try await run(["merge-base", a, b], in: root)
    }

    /// Extracts the project as it was at `commit` into a new temporary directory (the
    /// caller deletes it). `git archive` reads committed files only, and changes nothing in
    /// the repository.
    static func snapshot(of root: URL, commit full: String) async throws -> (directory: URL, commit: String) {
        // Where the project sits inside the repository, e.g. "ios/" or "".
        let prefix = try await run(["rev-parse", "--show-prefix"], in: root)
        let topLevel = URL(fileURLWithPath: try await run(["rev-parse", "--show-toplevel"], in: root))
        let base = try await commit(full, in: root)
        let commit = try await run(["rev-parse", "--short", base], in: root)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("strata-since-\(UUID().uuidString)")
        let tree = directory.appendingPathComponent("tree")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let archive = directory.appendingPathComponent("snapshot.tar")

        // `<commit>:<path>` is that directory's tree, so the archive holds just the project.
        // It must run from the top level: from a subdirectory, git archive only includes
        // paths under that subdirectory *within* the tree, which here is nothing.
        let treeish = prefix.isEmpty ? base : "\(base):\(prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix)"
        // The project directory may not exist yet at that commit: then the snapshot is empty.
        guard (try? await run(["cat-file", "-e", treeish], in: topLevel)) != nil else {
            return (directory, commit)
        }
        _ = try await run(["archive", "--format=tar", "-o", archive.path, treeish], in: topLevel)
        let untar = try await ProcessRunner.run("tar", ["-xf", archive.path, "-C", tree.path])
        guard untar.status == 0 else {
            throw Error(description: "Couldn't unpack the snapshot of \(commit).")
        }
        return (directory, commit)
    }
}
