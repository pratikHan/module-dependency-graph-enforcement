import Foundation
import StrataCore
import Yams

/// Turns the text of `strata.yml` into a `StrataConfig` (FR-7, FR-8).
///
/// Reads YAML as a tree of nodes rather than decoding it with `Codable`, so it can report
/// *every* problem with its line number, flag unknown keys (usually typos) with a
/// suggestion, and check that every group a rule mentions exists.
public enum ConfigParser {
    /// - Returns: the config, or nil when there are errors; plus every error and warning found.
    public static func parse(_ text: String, file: String = "strata.yml") -> (config: StrataConfig?, diagnostics: [Diagnostic]) {
        var parser = Parser(file: file)
        let config = parser.parse(text)
        let hasErrors = parser.diagnostics.contains { $0.severity == .error }
        return (hasErrors ? nil : config, parser.diagnostics)
    }
}

private let checkKeys = ["no_cycles", "no_implicit_dependencies", "no_unused_dependencies"]

private struct Parser {
    let file: String
    var diagnostics: [Diagnostic] = []

    mutating func error(_ message: String, _ node: Node?) {
        diagnostics.append(Diagnostic(.error, message, file: file, line: node?.mark?.line))
    }

    mutating func warning(_ message: String, _ node: Node?) {
        diagnostics.append(Diagnostic(.warning, message, file: file, line: node?.mark?.line))
    }

    // MARK: - Top level

    mutating func parse(_ text: String) -> StrataConfig {
        var config = StrataConfig()
        let root: Node?
        do {
            root = try Yams.compose(yaml: text)
        } catch let error as YamlError {
            switch error {
            case .scanner(_, let problem, let mark, _), .parser(_, let problem, let mark, _), .composer(_, let problem, let mark, _):
                // In YAML, `*name` refers to an anchor, so an unquoted *Feature pattern
                // produces a baffling "undefined alias" error. Explain it.
                let hint = problem.contains("alias") ? " Patterns that start with '*' must be quoted, e.g. \"*Feature\"." : ""
                diagnostics.append(Diagnostic(.error, "Invalid YAML: \(problem).\(hint)", file: file, line: mark.line))
            case .duplicatedKeysInMapping(let duplicates, _):
                // Report every repeat after the first occurrence, in file order.
                let repeats = duplicates.values.flatMap { $0.sorted { ($0.mark?.line ?? 0) < ($1.mark?.line ?? 0) }.dropFirst() }
                for key in repeats.sorted(by: { ($0.mark?.line ?? 0) < ($1.mark?.line ?? 0) }) {
                    self.error("Duplicate key '\(key.string ?? "?")'. Each key may appear only once in a mapping.", key)
                }
            default:
                diagnostics.append(Diagnostic(.error, "Invalid YAML: \(error)", file: file))
            }
            return config
        } catch {
            diagnostics.append(Diagnostic(.error, "Invalid YAML: \(error)", file: file))
            return config
        }
        // An empty file is a valid config: every check runs with its default severity.
        guard let root else { return config }
        guard let entries = mapping(root, "The config") else { return config }
        checkKnownKeys(entries, ["version", "exclude", "groups", "layers", "rules", "exceptions"], in: "the config")

        for entry in entries {
            switch entry.key {
            case "version":
                if let version = int(entry.value, "version"), version != StrataConfig.currentVersion {
                    error("Unsupported config version \(version). This version of Strata reads version \(StrataConfig.currentVersion).", entry.value)
                }
            case "exclude":
                config.exclude = stringList(entry.value, "exclude") ?? []
            case "groups":
                config.groups = parseGroups(entry.value)
            default:
                break
            }
        }
        // Groups first, so everything else can check the group names it uses.
        let groupNames = Set(config.groups.map(\.name))
        for entry in entries {
            switch entry.key {
            case "layers":
                config.layers = parseLayers(entry.value, groupNames: groupNames)
            case "rules":
                parseRules(entry.value, into: &config, groupNames: groupNames)
            default:
                break
            }
        }
        if let exceptions = entries.first(where: { $0.key == "exceptions" }) {
            config.exceptions = parseExceptions(exceptions.value, ruleIDs: Set(config.ruleIDs))
        }
        checkConsistency(config, entries: entries)
        return config
    }

    // MARK: - Groups

    mutating func parseGroups(_ node: Node) -> [StrataConfig.Group] {
        guard let entries = mapping(node, "groups") else { return [] }
        return entries.compactMap { entry in
            var group = StrataConfig.Group(name: entry.key, line: entry.keyNode.mark?.line)
            switch entry.value {
            case .scalar, .sequence:
                // Shorthand: `features: "*Feature"` or `core: [Networking, Persistence]`.
                group.modules = (stringList(entry.value, "group '\(entry.key)'") ?? []).map { Glob($0) }
            default:
                guard let fields = mapping(entry.value, "group '\(entry.key)'") else { return nil }
                checkKnownKeys(fields, ["modules", "paths", "tags", "kinds", "except"], in: "group '\(entry.key)'")
                for field in fields {
                    let list = stringList(field.value, "'\(field.key)' of group '\(entry.key)'") ?? []
                    switch field.key {
                    case "modules": group.modules = list.map { Glob($0) }
                    case "paths": group.paths = list.map { Glob($0) }
                    case "tags": group.tags = list
                    case "except": group.except = list.map { Glob($0) }
                    case "kinds":
                        group.kinds = list.compactMap { kind in
                            guard let parsed = Module.Kind(rawValue: kind), parsed != .unknown else {
                                error("Unknown module kind '\(kind)' in group '\(entry.key)'. Use one of: library, executable, test, macro, plugin.", field.value)
                                return nil
                            }
                            return parsed
                        }
                    default: break
                    }
                }
                if group.modules.isEmpty && group.paths.isEmpty && group.tags.isEmpty && group.kinds.isEmpty {
                    error("Group '\(entry.key)' selects no modules. Give it modules, paths, tags or kinds.", entry.keyNode)
                }
            }
            return group
        }
    }

    // MARK: - Layers

    mutating func parseLayers(_ node: Node, groupNames: Set<String>) -> StrataConfig.Layers? {
        var layers = StrataConfig.Layers(order: [], line: node.mark?.line)
        var orderNode = node
        if case .mapping = node {
            // Long form: `layers: { order: [...], allow_same_layer: false, severity: warning }`
            guard let fields = mapping(node, "layers") else { return nil }
            checkKnownKeys(fields, ["order", "allow_same_layer", "severity"], in: "layers")
            guard let order = fields.first(where: { $0.key == "order" }) else {
                error("'layers' needs an 'order': the list of groups, top layer first.", node)
                return nil
            }
            orderNode = order.value
            for field in fields {
                switch field.key {
                case "allow_same_layer": layers.allowSameLayer = bool(field.value, "allow_same_layer") ?? true
                case "severity": layers.severity = severity(field.value) ?? .error
                default: break
                }
            }
        }
        layers.order = stringList(orderNode, "layers") ?? []
        var seen: Set<String> = []
        for name in layers.order {
            checkGroupReference(name, groupNames: groupNames, in: "layers", orderNode)
            if !seen.insert(name).inserted {
                error("Group '\(name)' appears more than once in 'layers'.", orderNode)
            }
        }
        return layers
    }

    // MARK: - Rules

    mutating func parseRules(_ node: Node, into config: inout StrataConfig, groupNames: Set<String>) {
        guard case .sequence(let items) = node else {
            error("'rules' must be a list.", node)
            return
        }
        var seenChecks: Set<String> = []
        for item in items {
            guard let fields = mapping(item, "Each rule") else { continue }
            let keys = fields.map(\.key)

            if keys.contains("id") || keys.contains("from") {
                if let rule = parseDependencyRule(item, fields, groupNames: groupNames) {
                    config.dependencyRules.append(rule)
                }
                continue
            }
            guard fields.count == 1, let field = fields.first else {
                error("A rule that restricts dependencies needs an 'id' and a 'from' group.", item)
                continue
            }
            if checkKeys.contains(field.key) {
                if !seenChecks.insert(field.key).inserted {
                    error("'\(field.key)' is configured more than once.", field.keyNode)
                }
                let level = parseCheckSeverity(field.value, field.key)
                switch field.key {
                case "no_cycles": config.checks.noCycles = level ?? config.checks.noCycles
                case "no_implicit_dependencies": config.checks.noImplicitDependencies = level ?? config.checks.noImplicitDependencies
                default: config.checks.noUnusedDependencies = level ?? config.checks.noUnusedDependencies
                }
            } else if field.key == "limits" {
                if let limits = parseLimits(field.value, groupNames: groupNames) {
                    config.limits.append(limits)
                }
            } else if field.key == "layers" {
                error("Configure 'layers' at the top level of the config, not under 'rules'.", field.keyNode)
            } else {
                error("Unknown rule '\(field.key)'." + suggestion(for: field.key, among: checkKeys + ["limits"]), field.keyNode)
            }
        }
    }

    /// `no_cycles: error` or `no_cycles: { severity: error }`.
    mutating func parseCheckSeverity(_ node: Node, _ name: String) -> Severity? {
        if case .mapping = node {
            guard let fields = mapping(node, name) else { return nil }
            checkKnownKeys(fields, ["severity"], in: name)
            return fields.first { $0.key == "severity" }.flatMap { severity($0.value) }
        }
        return severity(node)
    }

    mutating func parseDependencyRule(_ node: Node, _ fields: [Entry], groupNames: Set<String>) -> StrataConfig.DependencyRule? {
        checkKnownKeys(fields, ["id", "from", "allow", "deny", "deny_modules", "message", "severity"], in: "a rule")
        guard let idField = fields.first(where: { $0.key == "id" }), let id = string(idField.value, "id") else {
            error("This rule needs an 'id', used in messages and exceptions.", node)
            return nil
        }
        guard fields.contains(where: { $0.key == "from" }) else {
            error("Rule '\(id)' needs a 'from' group.", node)
            return nil
        }
        var rule = StrataConfig.DependencyRule(id: id, from: [], line: node.mark?.line)
        for field in fields {
            switch field.key {
            case "from":
                rule.from = groupList(field.value, "'from' of rule '\(id)'", groupNames: groupNames)
            case "allow":
                rule.allow = groupList(field.value, "'allow' of rule '\(id)'", groupNames: groupNames)
            case "deny":
                rule.deny = groupList(field.value, "'deny' of rule '\(id)'", groupNames: groupNames)
            case "deny_modules":
                rule.denyModules = (stringList(field.value, "'deny_modules' of rule '\(id)'") ?? []).map { Glob($0) }
            case "message":
                rule.message = string(field.value, "'message' of rule '\(id)'")
            case "severity":
                rule.severity = severity(field.value) ?? .error
            default:
                break
            }
        }
        if rule.allow == nil && rule.deny.isEmpty && rule.denyModules.isEmpty {
            error("Rule '\(id)' doesn't restrict anything. Give it 'allow', 'deny' or 'deny_modules'.", node)
        }
        let both = Set(rule.allow ?? []).intersection(rule.deny).sorted()
        if !both.isEmpty {
            error("Rule '\(id)' both allows and denies \(both.map { "'\($0)'" }.joined(separator: ", ")).", node)
        }
        return rule
    }

    mutating func parseLimits(_ node: Node, groupNames: Set<String>) -> StrataConfig.Limits? {
        guard let fields = mapping(node, "limits") else { return nil }
        let metrics = ["max_fan_in", "max_fan_out", "max_transitive_dependencies", "max_depth"]
        checkKnownKeys(fields, ["id", "from", "severity"] + metrics, in: "limits")
        var limits = StrataConfig.Limits(line: node.mark?.line)
        for field in fields {
            switch field.key {
            case "id": limits.id = string(field.value, "id") ?? limits.id
            case "from": limits.from = groupList(field.value, "'from' of limits", groupNames: groupNames)
            case "severity": limits.severity = severity(field.value) ?? .warning
            case "max_fan_in": limits.maxFanIn = int(field.value, field.key)
            case "max_fan_out": limits.maxFanOut = int(field.value, field.key)
            case "max_transitive_dependencies": limits.maxTransitiveDependencies = int(field.value, field.key)
            case "max_depth": limits.maxDepth = int(field.value, field.key)
            default: break
            }
        }
        if !fields.contains(where: { metrics.contains($0.key) }) {
            error("'limits' sets no limit. Use \(metrics.joined(separator: ", ")).", node)
        }
        return limits
    }

    // MARK: - Exceptions

    mutating func parseExceptions(_ node: Node, ruleIDs: Set<String>) -> [StrataConfig.Exception] {
        guard case .sequence(let items) = node else {
            error("'exceptions' must be a list.", node)
            return []
        }
        return items.compactMap { item in
            guard let fields = mapping(item, "Each exception") else { return nil }
            checkKnownKeys(fields, ["from", "to", "rule", "reason"], in: "an exception")
            let value = { (key: String) in fields.first { $0.key == key } }
            guard let from = value("from").flatMap({ string($0.value, "'from'") }),
                  let to = value("to").flatMap({ string($0.value, "'to'") })
            else {
                error("An exception needs 'from' and 'to' modules.", item)
                return nil
            }
            guard let reasonField = value("reason"), let reason = string(reasonField.value, "'reason'"),
                  !reason.trimmingCharacters(in: .whitespaces).isEmpty
            else {
                error("The exception \(from) → \(to) needs a 'reason', so every exemption is documented.", item)
                return nil
            }
            let rule = value("rule").flatMap { string($0.value, "'rule'") }
            if let rule, !ruleIDs.contains(rule) {
                error("The exception \(from) → \(to) refers to unknown rule '\(rule)'." + suggestion(for: rule, among: Array(ruleIDs)), value("rule")?.value)
            }
            return StrataConfig.Exception(from: Glob(from), to: Glob(to), rule: rule, reason: reason, line: item.mark?.line)
        }
    }

    // MARK: - Whole-config checks

    mutating func checkConsistency(_ config: StrataConfig, entries: [Entry]) {
        let rulesNode = entries.first { $0.key == "rules" }?.value

        // Rule ids name rules in messages and exceptions, so they must be unique.
        var seen = Set(StrataConfig.builtInRuleIDs)
        for id in config.dependencyRules.map(\.id) + config.limits.map(\.id) where !seen.insert(id).inserted {
            let builtIn = StrataConfig.builtInRuleIDs.contains(id)
            error(builtIn ? "Rule id '\(id)' is reserved for a built-in rule." : "Rule id '\(id)' is used more than once.", rulesNode)
        }

        // An allow-list entry that the layer stack forbids can never take effect.
        guard let layers = config.layers else { return }
        let position = Dictionary(layers.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        for rule in config.dependencyRules {
            for from in rule.from {
                for allowed in rule.allow ?? [] {
                    guard let fromIndex = position[from], let allowedIndex = position[allowed] else { continue }
                    if allowedIndex < fromIndex || (allowedIndex == fromIndex && !layers.allowSameLayer) {
                        diagnostics.append(Diagnostic(
                            .warning,
                            "Rule '\(rule.id)' allows '\(from)' to depend on '\(allowed)', but 'layers' forbids it.",
                            file: file, line: rule.line
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Node helpers

    struct Entry {
        var key: String
        var keyNode: Node
        var value: Node
    }

    /// A mapping's entries, in file order. Reports non-mappings and non-string keys.
    /// (Yams already rejects duplicate keys while parsing.)
    mutating func mapping(_ node: Node, _ what: String) -> [Entry]? {
        guard case .mapping(let pairs) = node else {
            error("\(what) must be a mapping of keys to values.", node)
            return nil
        }
        var entries: [Entry] = []
        for (keyNode, value) in pairs {
            guard case .scalar(let key) = keyNode else {
                error("Keys in \(what.lowercasedFirst) must be plain names.", keyNode)
                continue
            }
            entries.append(Entry(key: key.string, keyNode: keyNode, value: value))
        }
        return entries
    }

    mutating func checkKnownKeys(_ entries: [Entry], _ known: [String], in what: String) {
        for entry in entries where !known.contains(entry.key) {
            error("Unknown key '\(entry.key)' in \(what)." + suggestion(for: entry.key, among: known), entry.keyNode)
        }
    }

    mutating func string(_ node: Node, _ what: String) -> String? {
        guard case .scalar(let scalar) = node else {
            error("\(what.capitalizedFirst) must be a single value.", node)
            return nil
        }
        return scalar.string
    }

    /// A single string or a list of strings.
    mutating func stringList(_ node: Node, _ what: String) -> [String]? {
        switch node {
        case .scalar(let scalar):
            return [scalar.string]
        case .sequence(let items):
            return items.compactMap { item in
                guard case .scalar(let scalar) = item else {
                    error("Every entry of \(what) must be a single value.", item)
                    return nil
                }
                return scalar.string
            }
        default:
            error("\(what.capitalizedFirst) must be a name or a list of names.", node)
            return nil
        }
    }

    mutating func groupList(_ node: Node, _ what: String, groupNames: Set<String>) -> [String] {
        let names = stringList(node, what) ?? []
        for name in names {
            checkGroupReference(name, groupNames: groupNames, in: what, node)
        }
        return names
    }

    mutating func checkGroupReference(_ name: String, groupNames: Set<String>, in what: String, _ node: Node) {
        if !groupNames.contains(name) {
            error("Unknown group '\(name)' in \(what)." + suggestion(for: name, among: Array(groupNames)), node)
        }
    }

    mutating func int(_ node: Node, _ what: String) -> Int? {
        guard let value = node.int, value >= 0 else {
            error("'\(what)' must be a whole number, 0 or more.", node)
            return nil
        }
        return value
    }

    mutating func bool(_ node: Node, _ what: String) -> Bool? {
        guard let value = node.bool else {
            error("'\(what)' must be true or false.", node)
            return nil
        }
        return value
    }

    mutating func severity(_ node: Node) -> Severity? {
        // `.string` is the scalar's raw text. YAML 1.1 would read a bare `off` as the
        // boolean false; we want the word.
        guard let text = node.string, let severity = Severity(rawValue: text) else {
            error("Severity must be error, warning or off.", node)
            return nil
        }
        return severity
    }

    /// " Did you mean 'x'?" for a near miss, otherwise "".
    func suggestion(for word: String, among candidates: [String]) -> String {
        let maximumDistance = max(2, word.count / 3)
        var best: (name: String, distance: Int)?
        for candidate in candidates.sorted() {
            let distance = editDistance(word.lowercased(), candidate.lowercased())
            if distance <= maximumDistance && distance < (best?.distance ?? .max) {
                best = (candidate, distance)
            }
        }
        return best.map { " Did you mean '\($0.name)'?" } ?? ""
    }
}

/// Levenshtein distance: the fewest single-character insertions, deletions or
/// substitutions that turn `a` into `b`.
func editDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    // previous[j] is the distance between the first i - 1 characters of a and the first j of b.
    var previous = Array(0...b.count)
    for i in a.indices {
        var current = [i + 1]
        for j in b.indices {
            let substitution = previous[j] + (a[i] == b[j] ? 0 : 1)
            let deletion = previous[j + 1] + 1
            let insertion = current[j] + 1
            current.append(min(substitution, deletion, insertion))
        }
        previous = current
    }
    return previous[b.count]
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
