import StrataCore

/// One broken rule (FR-11): which rule, which dependency, why, and where.
public struct Violation: Hashable, Sendable, Codable {
    public var ruleID: String
    /// `.error` or `.warning`; rules that are `.off` don't produce violations.
    public var severity: Severity
    public var from: String
    /// The dependency's target. Nil for rules about a single module, like limits.
    public var to: String?
    /// Why this is forbidden, in one sentence.
    public var reason: String
    /// The rule's own `message` from strata.yml, if it has one.
    public var hint: String?
    /// The offending `import` statements, when known.
    public var locations: [SourceLocation]
    /// For cycles: the full loop, e.g. ["A", "B", "A"].
    public var cycle: [String]?
    /// For limits: which limit was exceeded, e.g. "max_fan_out".
    public var metric: String?

    public init(
        ruleID: String,
        severity: Severity,
        from: String,
        to: String? = nil,
        reason: String,
        hint: String? = nil,
        locations: [SourceLocation] = [],
        cycle: [String]? = nil,
        metric: String? = nil
    ) {
        self.ruleID = ruleID
        self.severity = severity
        self.from = from
        self.to = to
        self.reason = reason
        self.hint = hint
        self.locations = locations
        self.cycle = cycle
        self.metric = metric
    }

    /// A stable identity for comparing runs (baselines, `--since`).
    ///
    /// Built only from things that don't change when unrelated code moves: the rule, the
    /// modules involved and, for limits, the metric. Line numbers, file paths and the
    /// measured value are left out, so editing a file above an import, moving a file, or a
    /// module growing from 12 to 13 dependencies doesn't make an old violation look new.
    public var key: String {
        if let cycle {
            // The same cycle can be reported from a different starting module, so use the set.
            return "\(ruleID) " + Set(cycle).sorted().joined(separator: ",")
        }
        return "\(ruleID) \(from) -> \(to ?? "")" + (metric.map { " \($0)" } ?? "")
    }

    /// The dependencies this violation is about: one edge, or every edge of a cycle.
    /// Exceptions match against these.
    public var edges: [(from: String, to: String?)] {
        guard let cycle, cycle.count > 1 else { return [(from, to)] }
        return zip(cycle, cycle.dropFirst()).map { ($0, $1) }
    }
}

/// A violation that an exception in strata.yml exempts.
public struct ExemptedViolation: Hashable, Sendable {
    public var violation: Violation
    public var exception: StrataConfig.Exception

    public init(violation: Violation, exception: StrataConfig.Exception) {
        self.violation = violation
        self.exception = exception
    }
}

/// Everything `strata check` found.
public struct CheckResult: Sendable {
    /// Violations that count, sorted by rule, then module.
    public var violations: [Violation]
    public var exempted: [ExemptedViolation]
    /// Exceptions that exempted nothing: the problem was fixed, so they can be removed.
    public var unusedExceptions: [StrataConfig.Exception]

    public init(violations: [Violation], exempted: [ExemptedViolation] = [], unusedExceptions: [StrataConfig.Exception] = []) {
        self.violations = violations
        self.exempted = exempted
        self.unusedExceptions = unusedExceptions
    }

    public var errorCount: Int { violations.filter { $0.severity == .error }.count }
    public var warningCount: Int { violations.filter { $0.severity == .warning }.count }
}
