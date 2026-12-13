import StrataCore
@testable import StrataRules
import Testing

/// Parses `yaml` and returns the config (nil on errors) and the diagnostics as "line: message".
func parse(_ yaml: String) -> (config: StrataConfig?, messages: [String]) {
    let (config, diagnostics) = ConfigParser.parse(yaml)
    return (config, diagnostics.map { "\($0.line.map(String.init) ?? "-"): \($0.severity.rawValue): \($0.message)" })
}

@Suite struct ConfigParserTests {
    @Test func emptyFileGivesDefaults() throws {
        let config = try #require(parse("").config)
        #expect(config == StrataConfig())
        #expect(config.checks.noCycles == .error)
        #expect(config.checks.noImplicitDependencies == .error)
        #expect(config.checks.noUnusedDependencies == .warning)
    }

    @Test func fullConfig() throws {
        let (config, messages) = parse("""
        version: 1
        exclude: [Tests/Fixtures, Examples]
        groups:
          app: App
          features: ["*Feature"]
          interfaces: { modules: ["*Interface", "*API"], except: [LegacyAPI] }
          data:
            paths: ["Packages/Data/**"]
            tags: ["package:Data"]
            kinds: [library]
          shared: [DesignSystem, Utilities]
        layers:
          order: [app, features, interfaces, data, shared]
          allow_same_layer: false
          severity: warning
        rules:
          - id: features-isolated
            from: features
            deny: features
            message: Talk through interfaces.
          - id: features-only-down
            from: [features]
            allow: [interfaces, shared]
            severity: warning
          - id: no-ui-in-data
            from: data
            deny_modules: [UIKit, "SwiftUI*"]
          - no_cycles: error
          - no_implicit_dependencies: { severity: warning }
          - no_unused_dependencies: off
          - limits:
              id: feature-size
              from: features
              max_fan_out: 10
              max_depth: 5
          - limits: { max_fan_in: 40, max_transitive_dependencies: 120, severity: error }
        exceptions:
          - from: LegacyCheckoutFeature
            to: ProfileFeature
            rule: features-isolated
            reason: JIRA-1234
          - from: "*Tests"
            to: "*"
            reason: Tests may use anything.
        """)
        #expect(messages == [])
        let c = try #require(config)

        #expect(c.exclude == ["Tests/Fixtures", "Examples"])
        #expect(c.groups.map(\.name) == ["app", "features", "interfaces", "data", "shared"])
        #expect(c.groups[0].modules == ["App"])
        #expect(c.groups[2] == StrataConfig.Group(name: "interfaces", modules: ["*Interface", "*API"], except: ["LegacyAPI"], line: 6))
        #expect(c.groups[3].paths == ["Packages/Data/**"])
        #expect(c.groups[3].tags == ["package:Data"])
        #expect(c.groups[3].kinds == [.library])

        #expect(c.layers == StrataConfig.Layers(order: ["app", "features", "interfaces", "data", "shared"], allowSameLayer: false, severity: .warning, line: 13))

        #expect(c.dependencyRules.map(\.id) == ["features-isolated", "features-only-down", "no-ui-in-data"])
        #expect(c.dependencyRules[0].deny == ["features"])
        #expect(c.dependencyRules[0].message == "Talk through interfaces.")
        #expect(c.dependencyRules[1].allow == ["interfaces", "shared"])
        #expect(c.dependencyRules[1].severity == .warning)
        #expect(c.dependencyRules[2].denyModules == ["UIKit", "SwiftUI*"])

        #expect(c.checks.noCycles == .error)
        #expect(c.checks.noImplicitDependencies == .warning)
        #expect(c.checks.noUnusedDependencies == .off, "a bare `off` is the word, not YAML's boolean false")

        #expect(c.limits.map(\.id) == ["feature-size", "limits"])
        #expect(c.limits[0].from == ["features"])
        #expect(c.limits[0].maxFanOut == 10)
        #expect(c.limits[1].maxTransitiveDependencies == 120)
        #expect(c.limits[1].severity == .error)

        #expect(c.exceptions.count == 2)
        #expect(c.exceptions[0].rule == "features-isolated")
        #expect(c.exceptions[1].rule == nil)
        #expect(c.exceptions[1].from == "*Tests")
    }

    // MARK: Errors, each with a line number

    @Test func invalidYAML() {
        let (config, messages) = parse("groups:\n  app: [App\n")
        #expect(config == nil)
        #expect(messages.count == 1)
        #expect(messages[0].hasPrefix("3: error: Invalid YAML"))
    }

    @Test func unquotedStarPatternExplainsTheYAMLRule() {
        #expect(parse("groups:\n  features: *Feature\n").messages == [
            "2: error: Invalid YAML: found undefined alias. Patterns that start with '*' must be quoted, e.g. \"*Feature\".",
        ])
    }

    @Test func typosGetSuggestions() {
        let (_, messages) = parse("""
        grups:
          app: App
        rules:
          - no_cylces: error
          - id: r
            from: app
            alow: app
        """)
        // Reported in the order they're found; 'groups' was misspelled, so no groups exist.
        #expect(messages == [
            "1: error: Unknown key 'grups' in the config. Did you mean 'groups'?",
            "4: error: Unknown rule 'no_cylces'. Did you mean 'no_cycles'?",
            "7: error: Unknown key 'alow' in a rule. Did you mean 'allow'?",
            "6: error: Unknown group 'app' in 'from' of rule 'r'.",
            "5: error: Rule 'r' doesn't restrict anything. Give it 'allow', 'deny' or 'deny_modules'.",
        ])
    }

    @Test func unknownGroupReferences() {
        let (_, messages) = parse("""
        groups:
          features: "*Feature"
          core: Core
        layers: [features, corr]
        rules:
          - id: r
            from: featurs
            deny: [core]
        """)
        #expect(messages == [
            "4: error: Unknown group 'corr' in layers. Did you mean 'core'?",
            "7: error: Unknown group 'featurs' in 'from' of rule 'r'. Did you mean 'features'?",
        ])
    }

    @Test func exceptionsNeedAReasonAndAKnownRule() {
        let (_, messages) = parse("""
        exceptions:
          - from: A
            to: B
          - from: A
            to: B
            reason: "  "
          - from: A
            to: B
            rule: no_cycle
            reason: Legacy.
        """)
        #expect(messages == [
            "2: error: The exception A → B needs a 'reason', so every exemption is documented.",
            "4: error: The exception A → B needs a 'reason', so every exemption is documented.",
            "9: error: The exception A → B refers to unknown rule 'no_cycle'. Did you mean 'no_cycles'?",
        ])
    }

    @Test func ruleShapeErrors() {
        let (_, messages) = parse("""
        groups:
          a: A
          b: B
        rules:
          - id: both
            from: a
            allow: [b]
            deny: [b]
          - from: a
            deny: b
          - deny: b
            severity: high
          - id: both
            from: a
            deny: b
          - id: no_cycles
            from: a
            deny: b
          - no_cycles: error
          - no_cycles: warning
          - layers: [a, b]
          - limits: { severity: error }
        """)
        #expect(messages == [
            "5: error: Rule 'both' both allows and denies 'b'.",
            "9: error: This rule needs an 'id', used in messages and exceptions.",
            "11: error: A rule that restricts dependencies needs an 'id' and a 'from' group.",
            "20: error: 'no_cycles' is configured more than once.",
            "21: error: Configure 'layers' at the top level of the config, not under 'rules'.",
            "22: error: 'limits' sets no limit. Use max_fan_in, max_fan_out, max_transitive_dependencies, max_depth.",
            "5: error: Rule id 'both' is used more than once.",
            "5: error: Rule id 'no_cycles' is reserved for a built-in rule.",
        ])
    }

    @Test func valueErrors() {
        let (_, messages) = parse("""
        version: 2
        groups:
          a: { kinds: [library, widget] }
          b: {}
          c: { modules: { nested: true } }
        layers: { order: [a, a], allow_same_layer: maybe }
        rules:
          - no_unused_dependencies: loud
          - limits: { max_depth: -1 }
        exceptions: { from: A }
        """)
        #expect(messages == [
            "1: error: Unsupported config version 2. This version of Strata reads version 1.",
            "3: error: Unknown module kind 'widget' in group 'a'. Use one of: library, executable, test, macro, plugin.",
            "4: error: Group 'b' selects no modules. Give it modules, paths, tags or kinds.",
            "5: error: 'modules' of group 'c' must be a name or a list of names.",
            "5: error: Group 'c' selects no modules. Give it modules, paths, tags or kinds.",
            "6: error: 'allow_same_layer' must be true or false.",
            "6: error: Group 'a' appears more than once in 'layers'.",
            "8: error: Severity must be error, warning or off.",
            "9: error: 'max_depth' must be a whole number, 0 or more.",
            "10: error: 'exceptions' must be a list.",
        ])
    }

    @Test func duplicateKeys() {
        let (_, messages) = parse("""
        groups:
          app: App
          app: Other
        """)
        #expect(messages == ["3: error: Duplicate key 'app'. Each key may appear only once in a mapping."])
    }

    @Test func allowListThatLayersForbidIsAWarningNotAnError() throws {
        let (config, messages) = parse("""
        groups:
          app: App
          features: "*Feature"
        layers: [app, features]
        rules:
          - id: features-up
            from: features
            allow: [app]
        """)
        #expect(config != nil)
        #expect(messages == ["6: warning: Rule 'features-up' allows 'features' to depend on 'app', but 'layers' forbids it."])
    }

    @Test func editDistance() {
        #expect(StrataRules.editDistance("kitten", "sitting") == 3)
        #expect(StrataRules.editDistance("", "abc") == 3)
        #expect(StrataRules.editDistance("same", "same") == 0)
    }
}
