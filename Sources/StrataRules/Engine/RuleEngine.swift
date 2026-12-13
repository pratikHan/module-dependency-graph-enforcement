import StrataCore

/// Checks a module graph against a resolved config (FR-10, FR-11).
///
/// Each rule is a small function from (graph, config) to violations. Exceptions are applied
/// at the end, so every rule is written as if there were none.
public enum RuleEngine {
    public static func check(_ graph: ModuleGraph, against resolved: ResolvedConfig) -> CheckResult {
        let config = resolved.config
        let context = Context(graph: graph, resolved: resolved)

        var found: [Violation] = []
        found += layerViolations(context)
        for rule in config.dependencyRules where rule.severity != .off {
            found += dependencyRuleViolations(rule, context)
        }
        if config.checks.noCycles != .off {
            found += cycleViolations(context, severity: config.checks.noCycles)
        }
        if config.checks.noImplicitDependencies != .off {
            found += implicitDependencyViolations(context, severity: config.checks.noImplicitDependencies)
        }
        if config.checks.noUnusedDependencies != .off {
            found += unusedDependencyViolations(context, severity: config.checks.noUnusedDependencies)
        }
        for limits in config.limits where limits.severity != .off {
            found += limitViolations(limits, context)
        }
        return applyExceptions(config.exceptions, to: found)
    }

    struct Context {
        let graph: ModuleGraph
        let resolved: ResolvedConfig

        func isFirstParty(_ module: String) -> Bool {
            graph[module]?.isFirstParty ?? false
        }

        /// Modules that `module` makes visible through `@_exported import`, transitively.
        func reexports(of module: String) -> Set<String> {
            var seen: Set<String> = []
            var queue = [module]
            while let next = queue.popLast() {
                for dependency in graph.dependencies(of: next) where dependency.isReexported && seen.insert(dependency.to).inserted {
                    queue.append(dependency.to)
                }
            }
            return seen
        }
    }

    // MARK: - Layers

    static func layerViolations(_ context: Context) -> [Violation] {
        guard let layers = context.resolved.config.layers, layers.severity != .off else { return [] }
        return context.graph.dependencies.compactMap { dependency in
            guard let fromLayer = context.resolved.layer(of: dependency.from),
                  let toLayer = context.resolved.layer(of: dependency.to)
            else { return nil }

            let reason: String
            if toLayer < fromLayer {
                reason = "Layer '\(layers.order[fromLayer])' must not depend on layer '\(layers.order[toLayer])', which is above it."
            } else if toLayer == fromLayer && !layers.allowSameLayer {
                reason = "Modules in layer '\(layers.order[fromLayer])' must not depend on each other."
            } else {
                return nil
            }
            return Violation(
                ruleID: "layers", severity: layers.severity, from: dependency.from, to: dependency.to,
                reason: reason, locations: dependency.importLocations
            )
        }
    }

    // MARK: - Dependency rules

    static func dependencyRuleViolations(_ rule: StrataConfig.DependencyRule, _ context: Context) -> [Violation] {
        let resolved = context.resolved
        let sources = Set(rule.from.flatMap { resolved.modules(in: $0) }).sorted()

        return sources.flatMap { module -> [Violation] in
            // Name the group the rule applies through, e.g. 'features'.
            let fromGroup = rule.from.first { resolved.groups(of: module).contains($0) } ?? module

            return context.graph.dependencies(of: module).compactMap { dependency in
                let targetGroups = resolved.groups(of: dependency.to)
                let reason: String

                if let denied = rule.deny.first(where: targetGroups.contains) {
                    reason = "'\(fromGroup)' must not depend on '\(denied)'."
                } else if rule.denyModules.contains(where: { $0.matches(dependency.to) }) {
                    reason = "'\(fromGroup)' must not depend on '\(dependency.to)'."
                } else if let allowed = rule.allow, context.isFirstParty(dependency.to),
                          !targetGroups.contains(where: allowed.contains)
                {
                    // Allow-lists restrict first-party targets. External and system modules
                    // are restricted by name with deny_modules.
                    let actual = targetGroups.isEmpty
                        ? "isn't in any group"
                        : "is in " + targetGroups.map { "'\($0)'" }.joined(separator: ", ")
                    let list = allowed.map { "'\($0)'" }.joined(separator: ", ")
                    reason = "'\(fromGroup)' may only depend on \(list); '\(dependency.to)' \(actual)."
                } else {
                    return nil
                }
                return Violation(
                    ruleID: rule.id, severity: rule.severity, from: module, to: dependency.to,
                    reason: reason, hint: rule.message, locations: dependency.importLocations
                )
            }
        }
    }

    // MARK: - Cycles

    static func cycleViolations(_ context: Context, severity: Severity) -> [Violation] {
        let graph = context.graph
        return graph.cycles().map { cycle in
            let edges = zip(cycle.path, cycle.path.dropFirst()).compactMap { graph.dependency(from: $0, to: $1) }
            var reason = "Dependency cycle: " + cycle.path.joined(separator: " → ") + "."
            if cycle.modules.count > cycle.path.count - 1 {
                reason += " \(cycle.modules.count) modules are tangled together: " + cycle.modules.joined(separator: ", ") + "."
            }
            return Violation(
                ruleID: "no_cycles", severity: severity, from: cycle.path[0], to: cycle.path[1],
                reason: reason, locations: edges.flatMap(\.importLocations).sorted(), cycle: cycle.path
            )
        }
    }

    // MARK: - Implicit dependencies

    static func implicitDependencyViolations(_ context: Context, severity: Severity) -> [Violation] {
        let graph = context.graph
        return graph.dependencies.compactMap { dependency in
            guard dependency.isImplicit, context.isFirstParty(dependency.from) else { return nil }
            // SDK frameworks are never declared, and modules we know nothing about may be
            // SDK frameworks missing from our list, so only known modules count.
            guard let target = graph[dependency.to], [.firstParty, .externalPackage].contains(target.origin) else { return nil }
            // Visible through a declared dependency's @_exported import: legitimately available.
            let declared = graph.dependencies(of: dependency.from).filter(\.isDeclared)
            if declared.contains(where: { context.reexports(of: $0.to).contains(dependency.to) }) { return nil }

            return Violation(
                ruleID: "no_implicit_dependencies", severity: severity, from: dependency.from, to: dependency.to,
                reason: "'\(dependency.from)' imports '\(dependency.to)' but doesn't declare it as a dependency.",
                locations: dependency.importLocations
            )
        }
    }

    // MARK: - Unused dependencies

    static func unusedDependencyViolations(_ context: Context, severity: Severity) -> [Violation] {
        let graph = context.graph
        return graph.dependencies.compactMap { dependency in
            guard dependency.isUnused, let source = graph[dependency.from], source.isFirstParty, source.kind != .plugin else { return nil }
            if let target = graph[dependency.to] {
                // Macro implementations and plugins are used by the build, never imported.
                // Executables (apps, app extensions) are depended on to build and embed them.
                if [.macro, .plugin, .executable].contains(target.kind) { return nil }
                // Linking a system framework you don't import is harmless: Swift links
                // imported frameworks by itself, and many projects list them anyway.
                if target.origin == .system { return nil }
            }

            let siblings = graph.dependencies(of: dependency.from)
            // A product with several modules counts as used when any of its modules is imported.
            if !dependency.products.isEmpty,
               siblings.contains(where: { $0.isImported && !$0.products.isDisjoint(with: dependency.products) })
            {
                return nil
            }
            // Depending on a module only for what it re-exports still uses it.
            let reexported = context.reexports(of: dependency.to)
            if siblings.contains(where: { $0.isImported && reexported.contains($0.to) }) { return nil }

            return Violation(
                ruleID: "no_unused_dependencies", severity: severity, from: dependency.from, to: dependency.to,
                reason: "'\(dependency.from)' declares a dependency on '\(dependency.to)' but never imports it."
            )
        }
    }

    // MARK: - Limits

    static func limitViolations(_ limits: StrataConfig.Limits, _ context: Context) -> [Violation] {
        // Measure the architecture: system frameworks and test targets would only add noise.
        let measured = context.graph.subgraph(modules: { $0.origin != .system && $0.kind != .test })
        let metrics = Dictionary(uniqueKeysWithValues: measured.metrics().map { ($0.module, $0) })
        let scope = limits.from.isEmpty
            ? measured.modules.filter(\.isFirstParty).map(\.name)
            : Set(limits.from.flatMap { context.resolved.modules(in: $0) }).sorted()

        return scope.flatMap { module -> [Violation] in
            guard let m = metrics[module] else { return [] }
            let checks: [(String, String, Int, Int?)] = [
                ("fan-in", "max_fan_in", m.fanIn, limits.maxFanIn),
                ("fan-out", "max_fan_out", m.fanOut, limits.maxFanOut),
                ("transitive dependency count", "max_transitive_dependencies", m.transitiveDependencyCount, limits.maxTransitiveDependencies),
                ("depth", "max_depth", m.depth, limits.maxDepth),
            ]
            return checks.compactMap { name, key, value, limit in
                guard let limit, value > limit else { return nil }
                return Violation(
                    ruleID: limits.id, severity: limits.severity, from: module,
                    reason: "'\(module)' has a \(name) of \(value), above the limit of \(limit) (\(key)).",
                    metric: key
                )
            }
        }
    }

    // MARK: - Exceptions

    static func applyExceptions(_ exceptions: [StrataConfig.Exception], to violations: [Violation]) -> CheckResult {
        var remaining: [Violation] = []
        var exempted: [ExemptedViolation] = []
        var used = Array(repeating: false, count: exceptions.count)

        for violation in violations {
            let match = exceptions.indices.first { index in
                let exception = exceptions[index]
                guard exception.rule == nil || exception.rule == violation.ruleID else { return false }
                return violation.edges.contains { edge in
                    exception.from.matches(edge.from) && (edge.to.map(exception.to.matches) ?? true)
                }
            }
            if let match {
                used[match] = true
                exempted.append(ExemptedViolation(violation: violation, exception: exceptions[match]))
            } else {
                remaining.append(violation)
            }
        }

        let order = { (v: Violation) in [v.ruleID, v.from, v.to ?? "", v.reason] }
        return CheckResult(
            violations: remaining.sorted { order($0).lexicographicallyPrecedes(order($1)) },
            exempted: exempted,
            unusedExceptions: exceptions.indices.filter { !used[$0] }.map { exceptions[$0] }
        )
    }
}
