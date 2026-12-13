import Foundation
import StrataCore
@testable import StrataReporters
import StrataRules
import Testing

/// A small architecture with something of everything:
///
///     app:        App
///     features:   SearchFeature, ProfileFeature    (ProfileFeature → SearchFeature breaks features-isolated)
///     core:       Domain, Core, Utilities          (Core ⇄ Utilities is a cycle through an import)
///     ungrouped:  Analytics (declared, never imported), Alamofire (external)
let sampleDocument: GraphDocument = {
    var graph = ModuleGraph()
    for (name, kind) in [("App", Module.Kind.executable), ("SearchFeature", .library), ("ProfileFeature", .library),
                         ("Domain", .library), ("Core", .library), ("Utilities", .library), ("Analytics", .library)] {
        graph.add(Module(name: name, kind: kind, origin: .firstParty))
    }
    graph.add(Module(name: "Alamofire", kind: .library, origin: .externalPackage))
    func both(_ from: String, _ to: String) {
        graph.addDeclaredDependency(from: from, to: to)
        graph.addImport(from: from, to: to, at: SourceLocation(file: "Sources/\(from)/\(from).swift", line: 1))
    }
    both("App", "SearchFeature"); both("App", "ProfileFeature"); both("ProfileFeature", "SearchFeature")
    both("SearchFeature", "Domain"); both("Domain", "Core"); both("Core", "Utilities"); both("SearchFeature", "Alamofire")
    graph.addImport(from: "ProfileFeature", to: "Domain", at: SourceLocation(file: "Sources/ProfileFeature/P.swift", line: 2))
    graph.addImport(from: "Utilities", to: "Core", at: SourceLocation(file: "Sources/Utilities/U.swift", line: 3))
    graph.addDeclaredDependency(from: "App", to: "Analytics")

    let violations = [
        Violation(ruleID: "features-isolated", severity: .error, from: "ProfileFeature", to: "SearchFeature", reason: "'features' must not depend on 'features'."),
        Violation(ruleID: "no_implicit_dependencies", severity: .error, from: "ProfileFeature", to: "Domain", reason: "'ProfileFeature' imports 'Domain' but doesn't declare it."),
        Violation(ruleID: "no_cycles", severity: .error, from: "Core", to: "Utilities", reason: "Dependency cycle: Core → Utilities → Core.", cycle: ["Core", "Utilities", "Core"]),
        Violation(ruleID: "no_unused_dependencies", severity: .warning, from: "App", to: "Analytics", reason: "'App' declares 'Analytics' but never imports it."),
    ]
    let layers = ["app": 0, "SearchFeature": 1, "ProfileFeature": 1, "Domain": 2, "Core": 2, "Utilities": 2]
    return GraphDocument(
        title: "Sample \"app\" <graph>",
        graph: graph,
        layers: ["app", "features", "core"],
        layerOfModule: layers.filter { $0.key != "app" }.merging(["App": 0]) { a, _ in a },
        groupsOfModule: ["SearchFeature": ["features"], "ProfileFeature": ["features"]],
        violations: violations
    )
}()

@Suite struct GraphDocumentTests {
    @Test func evidenceAndVerdicts() {
        let doc = sampleDocument
        let edge = { (a: String, b: String) in doc.graph.dependency(from: a, to: b)! }
        #expect(doc.evidence(of: edge("App", "SearchFeature")) == .declaredAndImported)
        #expect(doc.evidence(of: edge("ProfileFeature", "Domain")) == .importedOnly)
        #expect(doc.evidence(of: edge("App", "Analytics")) == .declaredOnly)
        #expect(doc.verdict(of: edge("ProfileFeature", "SearchFeature")) == .error)
        #expect(doc.verdict(of: edge("Utilities", "Core")) == .cycle, "the cycle's second edge")
        #expect(doc.verdict(of: edge("App", "Analytics")) == .warning)
        #expect(doc.verdict(of: edge("App", "SearchFeature")) == .fine)
        #expect(doc.modulesInCycles == ["Core", "Utilities"])
    }

    @Test func violationsOutsideTheGraphAreDropped() {
        let focused = GraphDocument(title: "t", graph: sampleDocument.graph.neighborhood(of: "Core", depth: 1), violations: sampleDocument.violations)
        #expect(focused.violations.map(\.ruleID) == ["no_cycles"])
        #expect(focused.hiddenViolationCount == 3, "so the summary can still say they exist")
        #expect(sampleDocument.hiddenViolationCount == 0)
    }
}

@Suite struct GraphLayoutTests {
    let layout = GraphLayout(sampleDocument.graph)

    @Test func everyEdgePointsDownExceptWithinACycle() {
        for dependency in sampleDocument.graph.dependencies {
            let from = layout.nodes[dependency.from]!, to = layout.nodes[dependency.to]!
            if sampleDocument.modulesInCycles.isSuperset(of: [dependency.from, dependency.to]) {
                #expect(from.row == to.row, "a cycle shares a row")
            } else {
                #expect(to.row > from.row, "\(dependency.from) → \(dependency.to)")
            }
        }
    }

    @Test func edgesThatSkipRowsGetAWaypointPerRow() {
        let app = layout.nodes["App"]!, analytics = layout.nodes["Analytics"]!
        let waypoints = layout.waypoints[GraphLayout.key(from: "App", to: "Analytics")] ?? []
        #expect(waypoints.count == analytics.row - app.row - 1)
        #expect(waypoints.map(\.y) == waypoints.map(\.y).sorted(), "waypoints go downward")
        #expect(layout.nodes["ProfileFeature"]!.row == app.row + 1)
        #expect(layout.waypoints[GraphLayout.key(from: "App", to: "ProfileFeature")] == nil, "adjacent rows need none")
    }

    @Test func modulesInARowDoNotOverlapAndFitTheCanvas() {
        let rows = Dictionary(grouping: layout.nodes.values, by: \.row)
        for nodes in rows.values {
            let sorted = nodes.sorted { $0.x < $1.x }
            for (a, b) in zip(sorted, sorted.dropFirst()) {
                #expect(a.x + a.width / 2 < b.x - b.width / 2)
            }
        }
        #expect(layout.nodes.values.allSatisfy { $0.x - $0.width / 2 >= 0 && $0.x + $0.width / 2 <= layout.width })
    }

    @Test func deterministic() {
        #expect(GraphLayout(sampleDocument.graph).nodes == layout.nodes)
        #expect(GraphLayout(ModuleGraph()).nodes.isEmpty)
    }
}

@Suite struct GraphExportTests {
    @Test func dotSnapshot() {
        assertSnapshot(DOTExporter().render(sampleDocument), named: "sample.graph.dot")
    }

    @Test func mermaidSnapshot() {
        assertSnapshot(MermaidExporter().render(sampleDocument), named: "sample.graph.mmd")
    }

    @Test func htmlEmbedsTheGraphSafely() throws {
        let html = HTMLExporter().render(sampleDocument)
        #expect(html.contains("<title>Sample &quot;app&quot; &lt;graph&gt; · Strata</title>"))
        #expect(!html.contains("__DATA__") && !html.contains("__TITLE__"))

        // The embedded data parses, and can't end the <script> element early.
        let start = try #require(html.range(of: #"<script type="application/json" id="strata-data">"#))
        let end = try #require(html.range(of: "</script>", range: start.upperBound..<html.endIndex))
        let json = String(html[start.upperBound..<end.lowerBound])
        #expect(!json.contains("</"))
        let data = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect((data["nodes"] as? [Any])?.count == 8)
        let edges = try #require(data["edges"] as? [[String: Any]])
        let analytics = try #require(edges.first { $0["from"] as? String == "App" && $0["to"] as? String == "Analytics" })
        #expect(analytics["evidence"] as? String == "declaredOnly")
        #expect(analytics["verdict"] as? String == "warning")
        #expect((analytics["via"] as? [Any])?.isEmpty == false, "it skips rows")
        let summary = try #require(data["summary"] as? [String: Any])
        #expect(summary["errors"] as? Int == 3 && summary["warnings"] as? Int == 1 && summary["notShown"] as? Int == 0)
    }

    static let node: String? = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }

    @Test(.enabled(if: node != nil, "needs node to check the page's JavaScript"))
    func htmlScriptIsValidJavaScript() throws {
        let html = HTMLExporter().render(sampleDocument)
        let script = try #require(html.components(separatedBy: "<script>").last?.components(separatedBy: "</script>").first)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("strata-\(UUID().uuidString).js")
        try script.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.node!)
        process.arguments = ["--check", file.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
