import StrataCore
import StrataReporters
import StrataRules
import Testing

@Suite struct TextReporterTests {
    let plain = TextReporter(useColor: false)

    @Test func cleanRun() {
        let report = Report(result: CheckResult(violations: []), configFile: "strata.yml", moduleCount: 1, dependencyCount: 1)
        #expect(plain.render(report) == "✓ No violations in 1 module (1 dependency).\n")
    }

    @Test func violationsGroupedByRuleErrorsFirst() {
        let result = CheckResult(
            violations: [
                Violation(ruleID: "no_unused_dependencies", severity: .warning, from: "CheckoutFeature", to: "Analytics",
                          reason: "'CheckoutFeature' declares a dependency on 'Analytics' but never imports it."),
                Violation(ruleID: "features-isolated", severity: .error, from: "SearchFeature", to: "ProfileFeature",
                          reason: "'features' must not depend on 'features'.", hint: "Talk through interfaces.",
                          locations: [SourceLocation(file: "Sources/SearchFeature/Search.swift", line: 3)]),
                Violation(ruleID: "no_cycles", severity: .error, from: "Core", to: "Utilities",
                          reason: "Dependency cycle: Core → Utilities → Core.",
                          locations: [SourceLocation(file: "Sources/Core/Core.swift", line: 1), SourceLocation(file: "Sources/Utilities/U.swift", line: 1)],
                          cycle: ["Core", "Utilities", "Core"]),
                Violation(ruleID: "limits", severity: .warning, from: "App",
                          reason: "'App' has a fan-out of 12, above the limit of 10 (max_fan_out)."),
            ],
            exempted: [ExemptedViolation(
                violation: Violation(ruleID: "x", severity: .error, from: "A", to: "B", reason: "r"),
                exception: StrataConfig.Exception(from: "A", to: "B", reason: "Legacy.")
            )],
            unusedExceptions: [StrataConfig.Exception(from: "Old", to: "Gone", reason: "Fixed.", line: 30)]
        )
        let report = Report(
            result: result,
            diagnostics: [Diagnostic(.warning, "Pattern 'Serach*' in group 'features' matches no module.", file: "strata.yml", line: 4)],
            configFile: "strata.yml", moduleCount: 12, dependencyCount: 30
        )
        #expect(plain.render(report) == """
        strata.yml:4: warning: Pattern 'Serach*' in group 'features' matches no module.

        ✗ features-isolated · error · 1
          Talk through interfaces.

          SearchFeature → ProfileFeature
            'features' must not depend on 'features'.
            Sources/SearchFeature/Search.swift:3

        ✗ no_cycles · error · 1

          Core → Utilities → Core
            Dependency cycle: Core → Utilities → Core.
            Sources/Core/Core.swift:1
            Sources/Utilities/U.swift:1

        ! limits · warning · 1

          App
            'App' has a fan-out of 12, above the limit of 10 (max_fan_out).

        ! no_unused_dependencies · warning · 1

          CheckoutFeature → Analytics
            'CheckoutFeature' declares a dependency on 'Analytics' but never imports it.

        1 violation is exempted by exceptions in strata.yml.

        Exceptions that no longer match anything (the problem is gone, so remove them):
          strata.yml:30: Old → Gone

        ✗ 2 errors, 2 warnings in 12 modules (30 dependencies).

        """)
    }

    @Test func defaultsNoteWhenThereIsNoConfig() {
        let report = Report(
            result: CheckResult(violations: [Violation(ruleID: "no_cycles", severity: .warning, from: "A", to: "B", reason: "r")]),
            configFile: nil, moduleCount: 2, dependencyCount: 2
        )
        let output = plain.render(report)
        #expect(output.hasPrefix("No strata.yml found, so only the built-in checks ran. Run `strata init` to create one.\n\n"))
        #expect(output.hasSuffix("! 1 warning in 2 modules (2 dependencies).\n"))
    }

    @Test func comparisons() {
        let entry = Baseline.Entry(key: "no_unused_dependencies A -> Analytics", rule: "no_unused_dependencies", from: "A", to: "Analytics", reason: "r")
        let report = Report(
            result: CheckResult(violations: [Violation(ruleID: "no_implicit_dependencies", severity: .error, from: "B", to: "C", reason: "Because.")]),
            configFile: "strata.yml", moduleCount: 7, dependencyCount: 13,
            comparisons: [
                Report.Comparison(source: .baseline(file: "strata-baseline.json"), hiddenCount: 3, fixed: [entry]),
                Report.Comparison(source: .since(ref: "main", commit: "304fc38"), hiddenCount: 1),
            ]
        )
        #expect(plain.render(report).hasSuffix("""
        3 violations already recorded in strata-baseline.json are hidden.
        1 violation recorded in strata-baseline.json is fixed. Run `strata baseline` to remove it:
          no_unused_dependencies: A → Analytics

        Compared with main (304fc38): 1 violation that already existed there is hidden.

        ✗ 1 new error in 7 modules (13 dependencies).

        """))

        let clean = Report(result: CheckResult(violations: []), configFile: "strata.yml", moduleCount: 1, dependencyCount: 0,
                           comparisons: [Report.Comparison(source: .baseline(file: "strata-baseline.json"), hiddenCount: 0)])
        #expect(plain.render(clean) == """
        No violations recorded in strata-baseline.json remain.

        ✓ No new violations in 1 module (0 dependencies).

        """)
    }

    @Test func colorOnlyWhenAsked() {
        let report = Report(
            result: CheckResult(violations: [Violation(ruleID: "r", severity: .error, from: "A", to: "B", reason: "Because.")]),
            configFile: "strata.yml", moduleCount: 2, dependencyCount: 1
        )
        #expect(!plain.render(report).contains("\u{1B}["))
        let colored = TextReporter(useColor: true).render(report)
        #expect(colored.contains("\u{1B}[31;1m✗\u{1B}[0m"))
        #expect(colored.contains("\u{1B}[1mA → B\u{1B}[0m"))
    }
}
