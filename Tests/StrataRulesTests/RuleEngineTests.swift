import StrataCore
@testable import StrataRules
import Testing

/// A small app. All first-party libraries unless noted:
///
///     App → SearchFeature → SearchInterface → Domain
///     App → ProfileFeature → DesignSystem
///     SearchFeature → DesignSystem
func makeGraph(_ extra: (inout ModuleGraph) -> Void = { _ in }) -> ModuleGraph {
    var graph = ModuleGraph()
    for name in ["App", "SearchFeature", "ProfileFeature", "SearchInterface", "Domain", "DesignSystem"] {
        graph.add(Module(name: name, kind: name == "App" ? .executable : .library, origin: .firstParty))
    }
    for (from, to) in [
        ("App", "SearchFeature"), ("App", "ProfileFeature"), ("SearchFeature", "SearchInterface"),
        ("SearchFeature", "DesignSystem"), ("ProfileFeature", "DesignSystem"), ("SearchInterface", "Domain"),
    ] {
        graph.addDeclaredDependency(from: from, to: to)
        graph.addImport(from: from, to: to, at: SourceLocation(file: "Sources/\(from)/\(from).swift", line: 1))
    }
    extra(&graph)
    return graph
}

let baseConfig = """
groups:
  app: App
  features: "*Feature"
  interfaces: "*Interface"
  domain: Domain
  shared: DesignSystem

"""

/// Turns off the built-in checks, for tests about other rules.
let quiet = """

  - no_cycles: off
  - no_implicit_dependencies: off
  - no_unused_dependencies: off

"""

/// Runs the engine and returns violations as "rule: from → to".
func check(_ graph: ModuleGraph, _ yaml: String) throws -> CheckResult {
    let config = try #require(ConfigParser.parse(yaml).config, "config should parse")
    let (resolved, diagnostics) = ResolvedConfig.resolve(config, against: graph)
    #expect(!diagnostics.contains { $0.severity == .error })
    return RuleEngine.check(graph, against: resolved)
}

func summary(_ result: CheckResult) -> [String] {
    result.violations.map { "\($0.ruleID): \($0.from)" + ($0.to.map { " → \($0)" } ?? "") }
}

@Suite struct RuleEngineTests {
    @Test func cleanGraphHasNoViolations() throws {
        let result = try check(makeGraph(), baseConfig + "layers: [app, features, interfaces, domain, shared]")
        #expect(result.violations == [])
    }

    // MARK: Layers

    @Test func upwardDependencyBreaksLayers() throws {
        let graph = makeGraph { $0.addImport(from: "Domain", to: "SearchFeature", at: SourceLocation(file: "D.swift", line: 4)) }
        let result = try check(graph, baseConfig + "layers: [app, features, interfaces, domain, shared]\nrules:\n" + quiet)
        #expect(result.violations == [Violation(
            ruleID: "layers", severity: .error, from: "Domain", to: "SearchFeature",
            reason: "Layer 'domain' must not depend on layer 'features', which is above it.",
            locations: [SourceLocation(file: "D.swift", line: 4)]
        )])
    }

    @Test func sameLayerDependencies() throws {
        let graph = makeGraph { $0.addDeclaredDependency(from: "SearchFeature", to: "ProfileFeature") }
        let layers = "layers: [app, features, interfaces, domain, shared]"
        #expect(try check(graph, baseConfig + layers).violations.filter { $0.ruleID == "layers" }.isEmpty)

        let strict = baseConfig + "layers: { order: [app, features, interfaces, domain, shared], allow_same_layer: false }\nrules:\n" + quiet
        #expect(try check(graph, strict).violations.map(\.reason) == ["Modules in layer 'features' must not depend on each other."])
    }

    // MARK: Dependency rules

    @Test func denyGroups() throws {
        let graph = makeGraph { $0.addDeclaredDependency(from: "SearchFeature", to: "ProfileFeature") }
        let result = try check(graph, baseConfig + """
        rules:
          - id: features-isolated
            from: features
            deny: features
            message: Talk through interfaces.
        """ + quiet)
        #expect(summary(result) == ["features-isolated: SearchFeature → ProfileFeature"])
        #expect(result.violations[0].reason == "'features' must not depend on 'features'.")
        #expect(result.violations[0].hint == "Talk through interfaces.")
    }

    @Test func allowListOnlyRestrictsFirstPartyTargets() throws {
        let graph = makeGraph {
            $0.add(Module(name: "Alamofire", kind: .library, origin: .externalPackage))
            $0.add(Module(name: "Ungrouped", kind: .library, origin: .firstParty))
            $0.addDeclaredDependency(from: "ProfileFeature", to: "Alamofire")
            $0.addDeclaredDependency(from: "ProfileFeature", to: "Ungrouped")
        }
        let result = try check(graph, baseConfig + """
        rules:
          - id: features-only-down
            from: features
            allow: [interfaces, shared]
        """ + quiet)
        #expect(summary(result) == ["features-only-down: ProfileFeature → Ungrouped"])
        #expect(result.violations[0].reason == "'features' may only depend on 'interfaces', 'shared'; 'Ungrouped' isn't in any group.")
    }

    @Test func denyModulesCoversExternalAndSystemModules() throws {
        let graph = makeGraph {
            $0.add(Module(name: "UIKit", kind: .library, origin: .system))
            $0.addImport(from: "Domain", to: "UIKit", at: SourceLocation(file: "Sources/Domain/User.swift", line: 2))
        }
        let result = try check(graph, baseConfig + """
        rules:
          - id: pure-domain
            from: domain
            deny_modules: [UIKit, "SwiftUI*"]
            severity: warning
        """)
        #expect(result.violations == [Violation(
            ruleID: "pure-domain", severity: .warning, from: "Domain", to: "UIKit",
            reason: "'domain' must not depend on 'UIKit'.",
            locations: [SourceLocation(file: "Sources/Domain/User.swift", line: 2)]
        )])
    }

    // MARK: Built-in checks

    @Test func cyclesReportTheLoopAndAllImportLocations() throws {
        let graph = makeGraph { $0.addImport(from: "Domain", to: "SearchFeature", at: SourceLocation(file: "Sources/Domain/Bad.swift", line: 7)) }
        let result = try check(graph, baseConfig + "rules:\n  - no_implicit_dependencies: off")
        #expect(result.violations.count == 1)
        let cycle = result.violations[0]
        #expect(cycle.ruleID == "no_cycles")
        #expect(cycle.cycle == ["Domain", "SearchFeature", "SearchInterface", "Domain"])
        #expect(cycle.reason == "Dependency cycle: Domain → SearchFeature → SearchInterface → Domain.")
        #expect(cycle.locations.map(\.description) == [
            "Sources/Domain/Bad.swift:7", "Sources/SearchFeature/SearchFeature.swift:1", "Sources/SearchInterface/SearchInterface.swift:1",
        ])
    }

    @Test func implicitDependencies() throws {
        let graph = makeGraph {
            $0.add(Module(name: "UIKit", kind: .library, origin: .system))
            $0.add(Module(name: "Alamofire", kind: .library, origin: .externalPackage))
            $0.addImport(from: "SearchFeature", to: "Domain", at: SourceLocation(file: "S.swift", line: 3))       // first-party: counts
            $0.addImport(from: "SearchFeature", to: "Alamofire", at: SourceLocation(file: "S.swift", line: 4))    // external: counts
            $0.addImport(from: "SearchFeature", to: "UIKit", at: SourceLocation(file: "S.swift", line: 5))        // system: never declared
            $0.addImport(from: "SearchFeature", to: "Mystery", at: SourceLocation(file: "S.swift", line: 6))      // unknown: not judged
        }
        let result = try check(graph, baseConfig)
        #expect(summary(result) == [
            "no_implicit_dependencies: SearchFeature → Alamofire",
            "no_implicit_dependencies: SearchFeature → Domain",
        ])
        #expect(result.violations[1].reason == "'SearchFeature' imports 'Domain' but doesn't declare it as a dependency.")
    }

    @Test func reexportedModulesAreNotImplicit() throws {
        // App declares Umbrella; Umbrella re-exports Domain (through Middle, transitively).
        let graph = makeGraph {
            $0.add(Module(name: "Umbrella", kind: .library, origin: .firstParty))
            $0.add(Module(name: "Middle", kind: .library, origin: .firstParty))
            $0.addDeclaredDependency(from: "App", to: "Umbrella")
            $0.addImport(from: "App", to: "Umbrella", at: SourceLocation(file: "A.swift", line: 1))
            $0.addDeclaredDependency(from: "Umbrella", to: "Middle")
            $0.addImport(from: "Umbrella", to: "Middle", at: SourceLocation(file: "U.swift", line: 1), isReexported: true)
            $0.addDeclaredDependency(from: "Middle", to: "Domain")
            $0.addImport(from: "Middle", to: "Domain", at: SourceLocation(file: "M.swift", line: 1), isReexported: true)
            $0.addImport(from: "App", to: "Domain", at: SourceLocation(file: "A.swift", line: 2))
        }
        #expect(try check(graph, baseConfig).violations == [])
    }

    @Test func unusedDependencies() throws {
        let graph = makeGraph {
            $0.add(Module(name: "Analytics", kind: .library, origin: .firstParty))
            $0.add(Module(name: "Macros", kind: .macro, origin: .firstParty))
            $0.add(Module(name: "Lint", kind: .plugin, origin: .firstParty))
            $0.addDeclaredDependency(from: "SearchFeature", to: "Analytics")
            $0.addDeclaredDependency(from: "SearchFeature", to: "Macros")  // macro implementation: never imported
            $0.addDeclaredDependency(from: "SearchFeature", to: "Lint")    // plugin: never imported
            $0.add(Module(name: "ShopWidget", kind: .executable, origin: .firstParty))
            $0.add(Module(name: "UIKit", kind: .library, origin: .system))
            $0.addDeclaredDependency(from: "App", to: "ShopWidget")         // app extension: embedded, not imported
            $0.addDeclaredDependency(from: "App", to: "UIKit")              // system framework: linked, harmless
        }
        let result = try check(graph, baseConfig)
        #expect(result.violations == [Violation(
            ruleID: "no_unused_dependencies", severity: .warning, from: "SearchFeature", to: "Analytics",
            reason: "'SearchFeature' declares a dependency on 'Analytics' but never imports it."
        )])
    }

    @Test func aMultiModuleProductIsUsedWhenAnyOfItsModulesIsImported() throws {
        let graph = makeGraph {
            $0.add(Module(name: "CoreObjC", kind: .library, origin: .firstParty))
            $0.add(Module(name: "Other", kind: .library, origin: .firstParty))
            $0.addDeclaredDependency(from: "ProfileFeature", to: "Domain", product: "Core/CoreKit")
            $0.addDeclaredDependency(from: "ProfileFeature", to: "CoreObjC", product: "Core/CoreKit")
            $0.addImport(from: "ProfileFeature", to: "Domain", at: SourceLocation(file: "P.swift", line: 1))
            $0.addDeclaredDependency(from: "ProfileFeature", to: "Other", product: "Core/OtherKit")
        }
        #expect(summary(try check(graph, baseConfig)) == ["no_unused_dependencies: ProfileFeature → Other"])
    }

    @Test func checksCanBeTurnedOff() throws {
        let graph = makeGraph {
            $0.add(Module(name: "Analytics", kind: .library, origin: .firstParty))
            $0.addDeclaredDependency(from: "SearchFeature", to: "Analytics")
            $0.addImport(from: "Domain", to: "SearchFeature", at: SourceLocation(file: "D.swift", line: 1))
        }
        let result = try check(graph, baseConfig + """
        rules:
          - no_cycles: off
          - no_implicit_dependencies: off
          - no_unused_dependencies: off
        """)
        #expect(result.violations == [])
    }

    // MARK: Limits

    @Test func limitsIgnoreSystemModulesAndTests() throws {
        let graph = makeGraph {
            $0.add(Module(name: "Foundation", kind: .library, origin: .system))
            $0.add(Module(name: "SearchFeatureTests", kind: .test, origin: .firstParty))
            $0.addImport(from: "SearchFeature", to: "Foundation", at: SourceLocation(file: "S.swift", line: 1))
            $0.addDeclaredDependency(from: "SearchFeatureTests", to: "DesignSystem")
        }
        let result = try check(graph, baseConfig + """
        rules:
          - limits: { max_fan_out: 1, max_fan_in: 1 }
          - limits: { id: feature-depth, from: features, max_depth: 1, severity: error }
        """ + quiet)
        #expect(result.violations.map(\.reason) == [
            "'SearchFeature' has a depth of 2, above the limit of 1 (max_depth).",
            "'App' has a fan-out of 2, above the limit of 1 (max_fan_out).",
            "'DesignSystem' has a fan-in of 2, above the limit of 1 (max_fan_in).",
            "'SearchFeature' has a fan-out of 2, above the limit of 1 (max_fan_out).",
        ])
    }

    // MARK: Exceptions

    @Test func exceptionsExemptMatchingViolationsAndReportUnusedOnes() throws {
        let graph = makeGraph {
            $0.addDeclaredDependency(from: "SearchFeature", to: "ProfileFeature")
            $0.addDeclaredDependency(from: "ProfileFeature", to: "SearchInterface")
        }
        let result = try check(graph, baseConfig + """
        rules:
          - id: features-isolated
            from: features
            deny: features
        """ + quiet + """
        exceptions:
          - { from: SearchFeature, to: ProfileFeature, rule: features-isolated, reason: Legacy. }
          - { from: "*", to: "*", rule: no_cycles, reason: "Wrong rule, never used." }
          - { from: Gone, to: Domain, reason: Module was deleted. }
        """)
        #expect(result.violations == [])
        #expect(result.exempted.map(\.exception.reason) == ["Legacy."])
        #expect(result.unusedExceptions.map(\.reason) == ["Wrong rule, never used.", "Module was deleted."])
    }

    @Test func anExceptionOnAnyEdgeOfACycleExemptsTheCycle() throws {
        let graph = makeGraph { $0.addDeclaredDependency(from: "Domain", to: "SearchInterface") }
        let result = try check(graph, baseConfig + """
        exceptions:
          - { from: Domain, to: SearchInterface, reason: Being untangled in JIRA-7. }
        """)
        #expect(result.violations == [])
        // Without a `rule`, the exception covers every rule on that edge: here the cycle,
        // and the edge's unused-dependency warning (it's declared but never imported).
        #expect(result.exempted.map(\.violation.ruleID) == ["no_cycles", "no_unused_dependencies"])
    }

    @Test func violationsAreSortedByRuleThenModule() throws {
        let graph = makeGraph {
            $0.addImport(from: "ProfileFeature", to: "Domain", at: SourceLocation(file: "P.swift", line: 1))
            $0.addImport(from: "App", to: "Domain", at: SourceLocation(file: "A.swift", line: 1))
        }
        #expect(summary(try check(graph, baseConfig)) == [
            "no_implicit_dependencies: App → Domain",
            "no_implicit_dependencies: ProfileFeature → Domain",
        ])
    }
}
