import StrataCore
import StrataReporters
import StrataRules

/// One report that exercises every part of every format.
let sampleReport: Report = {
    let violations = [
        Violation(
            ruleID: "features-isolated", severity: .error, from: "SearchFeature", to: "ProfileFeature",
            reason: "'features' must not depend on 'features'.", hint: "Talk through \"interfaces\" & <protocols>.",
            locations: [SourceLocation(file: "Sources/Search Feature/Search.swift", line: 3)]
        ),
        Violation(
            ruleID: "no_cycles", severity: .error, from: "Core", to: "Utilities",
            reason: "Dependency cycle: Core → Utilities → Core.",
            locations: [SourceLocation(file: "Sources/Core/Core.swift", line: 1), SourceLocation(file: "Sources/Utilities/Utilities.swift", line: 2)],
            cycle: ["Core", "Utilities", "Core"]
        ),
        Violation(
            ruleID: "no_unused_dependencies", severity: .warning, from: "CheckoutFeature", to: "Analytics",
            reason: "'CheckoutFeature' declares a dependency on 'Analytics' but never imports it."
        ),
    ]
    let exception = StrataConfig.Exception(from: "Legacy*", to: "ProfileFeature", rule: "features-isolated", reason: "JIRA-1234, 100% temporary", line: 21)
    return Report(
        result: CheckResult(
            violations: violations,
            exempted: [ExemptedViolation(
                violation: Violation(ruleID: "features-isolated", severity: .error, from: "LegacyFeature", to: "ProfileFeature", reason: "r"),
                exception: exception
            )],
            unusedExceptions: [StrataConfig.Exception(from: "OldFeature", to: "Domain", reason: "Removed.", line: 25)]
        ),
        diagnostics: [Diagnostic(.warning, "Pattern 'Serach*' in group 'features' matches no module.", file: "strata.yml", line: 4)],
        configFile: "strata.yml",
        moduleCount: 12,
        dependencyCount: 30,
        comparisons: [
            Report.Comparison(
                source: .baseline(file: "strata-baseline.json"), hiddenCount: 2,
                fixed: [Baseline.Entry(key: "no_implicit_dependencies App -> Domain", rule: "no_implicit_dependencies", from: "App", to: "Domain", reason: "r")]
            ),
            Report.Comparison(source: .since(ref: "main", commit: "304fc38"), hiddenCount: 1),
        ],
        rules: [
            RuleDescriptor(id: "features-isolated", description: "Talk through \"interfaces\" & <protocols>.", severity: .error),
            RuleDescriptor(id: "layers", description: "Each layer may only depend on the layers below it: app → features.", severity: .error),
            RuleDescriptor(id: "no_cycles", description: "Modules must not depend on each other in a cycle.", severity: .error),
            RuleDescriptor(id: "no_unused_dependencies", description: "Every declared dependency must be imported.", severity: .warning),
        ],
        manifests: ["CheckoutFeature": "Packages/Checkout/Package.swift"],
        repositoryPathPrefix: "ios/"
    )
}()
