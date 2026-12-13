import StrataCore

/// A config applied to a concrete graph: which modules each group contains, and which
/// layer each module is in.
///
/// Parsing can only check the config against itself. Resolving checks it against the
/// project, and catches patterns that match nothing (usually a typo or a renamed module),
/// modules in two layers, and exceptions that no longer apply (FR-8).
public struct ResolvedConfig: Sendable {
    public let config: StrataConfig
    private let membersOfGroup: [String: [String]]
    private let groupsOfModule: [String: [String]]
    private let layerOfModule: [String: Int]

    /// First-party modules in `group`, sorted by name.
    public func modules(in group: String) -> [String] {
        membersOfGroup[group] ?? []
    }

    /// Groups `module` belongs to, in config order.
    public func groups(of module: String) -> [String] {
        groupsOfModule[module] ?? []
    }

    /// Index of the module's layer in `config.layers.order` (0 is the top), or nil.
    public func layer(of module: String) -> Int? {
        layerOfModule[module]
    }

    public static func resolve(
        _ config: StrataConfig,
        against graph: ModuleGraph,
        file: String = "strata.yml"
    ) -> (resolved: ResolvedConfig, diagnostics: [Diagnostic]) {
        var diagnostics: [Diagnostic] = []
        func warn(_ message: String, line: Int?) {
            diagnostics.append(Diagnostic(.warning, message, file: file, line: line))
        }

        // Groups only contain your own modules. External ones are restricted by name with
        // `deny_modules`.
        let firstParty = graph.modules.filter(\.isFirstParty)

        var membersOfGroup: [String: [String]] = [:]
        var groupsOfModule: [String: [String]] = [:]
        for group in config.groups {
            let members = firstParty.filter(group.contains).map(\.name)
            membersOfGroup[group.name] = members
            for member in members {
                groupsOfModule[member, default: []].append(group.name)
            }

            if members.isEmpty {
                warn("Group '\(group.name)' matches no modules.", line: group.line)
                continue
            }
            // A pattern that matches nothing in a non-empty group is usually a typo or a
            // module that was renamed.
            for pattern in group.modules where !firstParty.contains(where: { pattern.matches($0.name) }) {
                warn("Pattern '\(pattern)' in group '\(group.name)' matches no module.", line: group.line)
            }
            for pattern in group.paths where !firstParty.contains(where: { $0.path.map(pattern.matchesPath) ?? false }) {
                warn("Path pattern '\(pattern)' in group '\(group.name)' matches no module.", line: group.line)
            }
            for tag in group.tags where !firstParty.contains(where: { $0.tags.contains(tag) }) {
                warn("Tag '\(tag)' in group '\(group.name)' matches no module.", line: group.line)
            }
        }

        var layerOfModule: [String: Int] = [:]
        if let layers = config.layers {
            for (index, group) in layers.order.enumerated() {
                for module in membersOfGroup[group] ?? [] {
                    if let existing = layerOfModule[module] {
                        diagnostics.append(Diagnostic(
                            .error,
                            "Module '\(module)' is in layers '\(layers.order[existing])' and '\(group)'. A module can only be in one layer.",
                            file: file, line: layers.line
                        ))
                    } else {
                        layerOfModule[module] = index
                    }
                }
            }
        }

        // Exceptions can name external modules too (`to: UIKit`), so check against all modules.
        let allModules = graph.moduleNames
        for exception in config.exceptions {
            for (side, pattern) in [("from", exception.from), ("to", exception.to)]
            where !allModules.contains(where: pattern.matches) {
                warn("The exception \(exception.from) → \(exception.to) no longer applies: '\(side)' matches no module.", line: exception.line)
            }
        }

        let resolved = ResolvedConfig(
            config: config,
            membersOfGroup: membersOfGroup,
            groupsOfModule: groupsOfModule,
            layerOfModule: layerOfModule
        )
        return (resolved, diagnostics)
    }
}

extension StrataConfig.Group {
    /// Whether `module` belongs to this group. See `StrataConfig.Group` for the rules.
    public func contains(_ module: Module) -> Bool {
        guard module.isFirstParty else { return false }
        if !kinds.isEmpty && !kinds.contains(module.kind) { return false }
        if except.contains(where: { $0.matches(module.name) }) { return false }

        let hasSelectors = !modules.isEmpty || !paths.isEmpty || !tags.isEmpty
        if !hasSelectors { return true }  // only `kinds` given: every module of those kinds
        return modules.contains { $0.matches(module.name) }
            || paths.contains { pattern in module.path.map(pattern.matchesPath) ?? false }
            || tags.contains { module.tags.contains($0) }
    }
}
