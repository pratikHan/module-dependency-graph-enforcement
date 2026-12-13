import StrataCore

/// How seriously a rule's violations are taken.
public enum Severity: String, Hashable, Sendable, Codable, CaseIterable {
    /// Fails `strata check`.
    case error
    /// Reported, but doesn't fail the check.
    case warning
    /// The rule doesn't run.
    case off
}

/// The contents of `strata.yml` (FR-7): which modules form which groups, and which
/// dependencies between them are allowed.
public struct StrataConfig: Hashable, Sendable {
    public static let fileNames = ["strata.yml", "strata.yaml"]
    public static let currentVersion = 1

    public var version = StrataConfig.currentVersion
    /// Paths relative to the repository root that Strata ignores entirely.
    public var exclude: [String] = []
    public var groups: [Group] = []
    public var layers: Layers?
    public var checks = Checks()
    public var dependencyRules: [DependencyRule] = []
    public var limits: [Limits] = []
    public var exceptions: [Exception] = []

    public init() {}

    /// Rule ids that are always defined, whether or not the config mentions them.
    public static let builtInRuleIDs = ["layers", "no_cycles", "no_implicit_dependencies", "no_unused_dependencies"]

    /// Every rule id defined by this config: built-ins, dependency rules and limits.
    public var ruleIDs: [String] {
        Self.builtInRuleIDs + dependencyRules.map(\.id) + limits.map(\.id)
    }

    /// A named set of first-party modules.
    ///
    /// A module belongs to the group when it matches any of `modules`, `paths` or `tags`
    /// (or when only `kinds` is given), has one of `kinds` if any are listed, and matches
    /// none of `except`.
    public struct Group: Hashable, Sendable {
        public var name: String
        /// Module name patterns, e.g. `*Feature`.
        public var modules: [Glob] = []
        /// Source path patterns relative to the repository root, e.g. `Packages/Data/**`.
        public var paths: [Glob] = []
        /// Module tags, e.g. `package:Core`.
        public var tags: [String] = []
        /// Only modules of these kinds, e.g. `[library]`.
        public var kinds: [Module.Kind] = []
        /// Module name patterns to leave out, e.g. `FeatureFlags` from `*Feature*`.
        public var except: [Glob] = []
        /// Line in `strata.yml`, for messages.
        public var line: Int?

        public init(name: String, modules: [Glob] = [], paths: [Glob] = [], tags: [String] = [],
                    kinds: [Module.Kind] = [], except: [Glob] = [], line: Int? = nil)
        {
            self.name = name
            self.modules = modules
            self.paths = paths
            self.tags = tags
            self.kinds = kinds
            self.except = except
            self.line = line
        }
    }

    /// An ordered layer stack: each layer may only depend on the layers after it.
    public struct Layers: Hashable, Sendable {
        /// Group names, top layer first.
        public var order: [String]
        /// Whether modules in the same layer may depend on each other.
        public var allowSameLayer = true
        public var severity: Severity = .error
        public var line: Int?

        public init(order: [String], allowSameLayer: Bool = true, severity: Severity = .error, line: Int? = nil) {
            self.order = order
            self.allowSameLayer = allowSameLayer
            self.severity = severity
            self.line = line
        }
    }

    /// Built-in graph checks and their severities.
    public struct Checks: Hashable, Sendable {
        public var noCycles: Severity = .error
        /// A first-party module imports another module without declaring it.
        public var noImplicitDependencies: Severity = .error
        /// A declared dependency is never imported.
        public var noUnusedDependencies: Severity = .warning

        public init() {}
    }

    /// "Modules in `from` may (only) depend on …" / "… must not depend on …".
    public struct DependencyRule: Hashable, Sendable {
        public var id: String
        /// Groups the rule applies to.
        public var from: [String]
        /// When set, these groups are the *only* first-party groups `from` may depend on.
        public var allow: [String]?
        /// Groups `from` must not depend on.
        public var deny: [String] = []
        /// Module name patterns `from` must not depend on, including external and system
        /// modules, e.g. `UIKit` in a domain layer.
        public var denyModules: [Glob] = []
        /// Shown with each violation, e.g. "Features must talk through interfaces."
        public var message: String?
        public var severity: Severity = .error
        public var line: Int?

        public init(id: String, from: [String], allow: [String]? = nil, deny: [String] = [], denyModules: [Glob] = [],
                    message: String? = nil, severity: Severity = .error, line: Int? = nil)
        {
            self.id = id
            self.from = from
            self.allow = allow
            self.deny = deny
            self.denyModules = denyModules
            self.message = message
            self.severity = severity
            self.line = line
        }
    }

    /// Size limits per module (FR-7, FR-15). Unset limits aren't checked.
    public struct Limits: Hashable, Sendable {
        public var id = "limits"
        /// Groups the limits apply to; empty means every first-party module.
        public var from: [String] = []
        public var maxFanIn: Int?
        public var maxFanOut: Int?
        public var maxTransitiveDependencies: Int?
        public var maxDepth: Int?
        public var severity: Severity = .warning
        public var line: Int?

        public init(id: String = "limits", from: [String] = [], maxFanIn: Int? = nil, maxFanOut: Int? = nil,
                    maxTransitiveDependencies: Int? = nil, maxDepth: Int? = nil, severity: Severity = .warning, line: Int? = nil)
        {
            self.id = id
            self.from = from
            self.maxFanIn = maxFanIn
            self.maxFanOut = maxFanOut
            self.maxTransitiveDependencies = maxTransitiveDependencies
            self.maxDepth = maxDepth
            self.severity = severity
            self.line = line
        }
    }

    /// A documented exemption: dependencies from `from` to `to` don't violate `rule`
    /// (or any rule, when `rule` is nil).
    public struct Exception: Hashable, Sendable {
        public var from: Glob
        public var to: Glob
        public var rule: String?
        /// Required, so every exemption explains itself.
        public var reason: String
        public var line: Int?

        public init(from: Glob, to: Glob, rule: String? = nil, reason: String, line: Int? = nil) {
            self.from = from
            self.to = to
            self.rule = rule
            self.reason = reason
            self.line = line
        }
    }
}
