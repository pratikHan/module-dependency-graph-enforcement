/// A rule that runs, described for reports that list rules (SARIF, JUnit).
public struct RuleDescriptor: Hashable, Sendable, Codable {
    public var id: String
    public var description: String
    public var severity: Severity

    public init(id: String, description: String, severity: Severity) {
        self.id = id
        self.description = description
        self.severity = severity
    }
}

extension StrataConfig {
    /// Every rule this config runs (severity not `off`), in a stable order.
    public var activeRules: [RuleDescriptor] {
        var rules: [RuleDescriptor] = []
        if let layers, layers.severity != .off {
            rules.append(RuleDescriptor(
                id: "layers",
                description: "Each layer may only depend on the layers below it: " + layers.order.joined(separator: " → ") + ".",
                severity: layers.severity
            ))
        }
        for rule in dependencyRules where rule.severity != .off {
            rules.append(RuleDescriptor(id: rule.id, description: rule.message ?? rule.summary, severity: rule.severity))
        }
        let checks: [(String, Severity, String)] = [
            ("no_cycles", checks.noCycles, "Modules must not depend on each other in a cycle."),
            ("no_implicit_dependencies", checks.noImplicitDependencies, "Every imported module must be declared as a dependency."),
            ("no_unused_dependencies", checks.noUnusedDependencies, "Every declared dependency must be imported."),
        ]
        for (id, severity, description) in checks where severity != .off {
            rules.append(RuleDescriptor(id: id, description: description, severity: severity))
        }
        for limits in limits where limits.severity != .off {
            rules.append(RuleDescriptor(id: limits.id, description: limits.summary, severity: limits.severity))
        }
        return rules
    }
}

extension StrataConfig.DependencyRule {
    /// "'features' must not depend on 'features'; may only depend on 'interfaces'."
    var summary: String {
        let from = self.from.map { "'\($0)'" }.joined(separator: ", ")
        var parts: [String] = []
        if !deny.isEmpty { parts.append("must not depend on " + deny.map { "'\($0)'" }.joined(separator: ", ")) }
        if !denyModules.isEmpty { parts.append("must not use " + denyModules.map { "'\($0)'" }.joined(separator: ", ")) }
        if let allow { parts.append("may only depend on " + allow.map { "'\($0)'" }.joined(separator: ", ")) }
        return "\(from) " + parts.joined(separator: "; ") + "."
    }
}

extension StrataConfig.Limits {
    /// "Size limits for 'features': max_fan_out 10, max_depth 6."
    var summary: String {
        let values: [(String, Int?)] = [
            ("max_fan_in", maxFanIn), ("max_fan_out", maxFanOut),
            ("max_transitive_dependencies", maxTransitiveDependencies), ("max_depth", maxDepth),
        ]
        let scope = from.isEmpty ? "" : " for " + from.map { "'\($0)'" }.joined(separator: ", ")
        return "Size limits\(scope): " + values.compactMap { name, value in value.map { "\(name) \($0)" } }.joined(separator: ", ") + "."
    }
}
