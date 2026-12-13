import Foundation
import StrataTestSupport
import Testing

@Suite struct GraphCommandTests {
    @Test func htmlGoesToAFileByDefault() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        let result = try CLI.run("graph", workspace.root.path, in: workspace.root)
        #expect(result.status == 0)
        // 11, not the 13 that check counts: system frameworks (Foundation, XCTest) are left out.
        #expect(result.stdout == "Wrote strata-graph.html (9 modules, 11 dependencies).\n")
        let html = try workspace.read("strata-graph.html")
        #expect(html.hasPrefix("<!doctype html>"))
        #expect(html.contains(#""layers":["app","features","interfaces","data","domain","shared"]"#))
    }

    @Test func dotAndMermaidGoToStandardOutput() throws {
        let path = Fixtures.url("spm-import-cycle").path
        let dot = try CLI.run("graph", path, "--format", "dot")
        #expect(dot.status == 0)
        #expect(dot.stdout.hasPrefix("digraph \"spm-import-cycle\" {"))
        #expect(dot.stdout.contains(##""Utilities" -> "Core" [style=dashed, color="#7c3aed""##))
        let mermaid = try CLI.run("graph", path, "--format", "mermaid")
        #expect(mermaid.stdout.hasPrefix("flowchart TD\n"))
    }

    @Test func focusShowsANeighborhood() throws {
        let result = try CLI.run("graph", Fixtures.url("spm-layered").path, "--format", "dot", "--focus", "SearchInterface", "--depth", "1")
        #expect(result.stdout.contains(#""SearchFeature" -> "SearchInterface";"#))
        #expect(result.stdout.contains(#""SearchInterface" -> "Domain";"#))
        #expect(!result.stdout.contains("\"App\""))

        let typo = try CLI.run("graph", Fixtures.url("spm-layered").path, "--focus", "SerchFeature")
        #expect(typo.status == 2)
        #expect(typo.stderr == "error: No module named 'SerchFeature'. Did you mean 'SearchFeature'?\n")
    }

    @Test func externalModulesOnlyWhenAsked() throws {
        let path = Fixtures.url("spm-multi-package").path
        #expect(try !CLI.run("graph", path, "--format", "dot").stdout.contains("Alamofire"))
        #expect(try CLI.run("graph", path, "--format", "dot", "--external").stdout.contains(#""Alamofire" [style="rounded,filled,dashed""#))
    }
}

@Suite struct ExplainAndMetricsCommandTests {
    @Test func explain() throws {
        let result = try CLI.run("explain", "SearchFeature", "Domain", Fixtures.url("spm-layered").path)
        #expect(result.status == 0)
        #expect(result.stdout.hasPrefix("'SearchFeature' depends on 'Domain' in 2 ways:\n"))
        #expect(try CLI.run("explain", "SearchFeature", "Domian", Fixtures.url("spm-layered").path).status == 2)
    }

    @Test func metrics() throws {
        let csv = try CLI.run("metrics", Fixtures.url("spm-layered").path, "--format", "csv", "--sort", "impact")
        #expect(csv.status == 0)
        let lines = csv.stdout.split(separator: "\n")
        #expect(lines.first == "module,fan_in,fan_out,instability,depth,transitive_dependencies,rebuild_impact")
        #expect(lines.dropFirst().first?.hasPrefix("Domain,") == true, "most rebuilt first")
        #expect(lines.count == 9, "8 modules, tests excluded")
    }
}

@Suite struct DiffCommandTests {
    @Test func rangesWorkLikeGitDiff() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        try workspace.makeRepository()
        let path = workspace.root.path

        // Uncommitted: compared with the working tree.
        try workspace.append("import Domain\n", to: "Sources/App/App.swift")
        let working = try CLI.run("diff", "main", path)
        #expect(working.status == 0)
        #expect(working.stdout.hasPrefix("Module graph changes from main ("))
        #expect(working.stdout.hasSuffix("""
        to the working tree:

        1 dependency added.

          + App → Domain  (imported, not declared)

        """))

        // Committed on the branch: A..B and A...B.
        try workspace.git("commit", "-q", "-am", "App imports Domain")
        #expect(try CLI.run("diff", "main..HEAD", path).stdout.contains("+ App → Domain"))
        let pullRequest = try CLI.run("diff", "main...HEAD", path, "--format", "markdown")
        #expect(pullRequest.stdout.contains("| ➕ | `App` → `Domain` | imported, not declared |"))
        #expect(pullRequest.stdout.contains("From the merge base of main and HEAD ("))

        // Nothing changed between two identical points.
        #expect(try CLI.run("diff", "HEAD..HEAD", path).stdout.hasSuffix("No changes to the module graph.\n"))
    }

    @Test func badRefsExitTwo() throws {
        let workspace = try Workspace(fixture: "spm-layered")
        try workspace.makeRepository()
        let result = try CLI.run("diff", "nope..HEAD", workspace.root.path)
        #expect(result.status == 2)
        #expect(result.stderr == "error: nope..HEAD: 'nope' isn't a commit in this repository.\n")
    }
}
