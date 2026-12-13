/// A wildcard pattern for module names and paths.
///
/// | Pattern | Matches |
/// |---------|---------|
/// | `*`     | any run of characters (in paths: within one directory) |
/// | `?`     | exactly one character (in paths: not `/`) |
/// | `**`    | in paths: anything, across directories |
/// | `**/`   | in paths: zero or more whole directories |
///
/// Matching is case-sensitive, like Swift module names.
public struct Glob: Hashable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let pattern: String

    public init(_ pattern: String) {
        self.pattern = pattern
    }

    public init(stringLiteral pattern: String) {
        self.init(pattern)
    }

    public var description: String { pattern }

    /// True when the pattern has no wildcards, so it names exactly one thing.
    public var isLiteral: Bool {
        !pattern.contains { $0 == "*" || $0 == "?" }
    }

    /// Matches a module name. `*` matches any characters.
    public func matches(_ name: String) -> Bool {
        Self.match(tokens(isPath: false), Array(name.unicodeScalars))
    }

    /// Matches a `/`-separated path. `*` and `?` stay within one directory; `**` crosses them.
    public func matchesPath(_ path: String) -> Bool {
        Self.match(tokens(isPath: true), Array(path.unicodeScalars))
    }

    // MARK: - Matching

    private enum Token: Equatable {
        case literal(Unicode.Scalar)
        /// `?`
        case one(crossesSlash: Bool)
        /// `*`, or `**` when it crosses slashes.
        case star(crossesSlash: Bool)
        /// `**/`: empty, or anything ending in `/`.
        case directories
    }

    private func tokens(isPath: Bool) -> [Token] {
        let scalars = Array(pattern.unicodeScalars)
        var tokens: [Token] = []
        var index = 0
        while index < scalars.count {
            switch scalars[index] {
            case "*" where index + 1 < scalars.count && scalars[index + 1] == "*":
                index += 2
                if isPath && index < scalars.count && scalars[index] == "/" {
                    index += 1
                    tokens.append(.directories)
                } else {
                    tokens.append(.star(crossesSlash: true))
                }
                continue
            case "*":
                tokens.append(.star(crossesSlash: !isPath))
            case "?":
                tokens.append(.one(crossesSlash: !isPath))
            case let scalar:
                tokens.append(.literal(scalar))
            }
            index += 1
        }
        return tokens
    }

    /// Dynamic programming: `matches[t][s]` is whether `tokens[t...]` matches `text[s...]`.
    /// Filled from the end, so each cell only looks at cells already computed. Runs in
    /// O(tokens × text²) at worst; patterns and names are short.
    private static func match(_ tokens: [Token], _ text: [Unicode.Scalar]) -> Bool {
        let slash: Unicode.Scalar = "/"
        var matches = Array(repeating: Array(repeating: false, count: text.count + 1), count: tokens.count + 1)
        matches[tokens.count][text.count] = true

        for t in stride(from: tokens.count - 1, through: 0, by: -1) {
            for s in stride(from: text.count, through: 0, by: -1) {
                let hasCharacter = s < text.count
                switch tokens[t] {
                case .literal(let scalar):
                    matches[t][s] = hasCharacter && text[s] == scalar && matches[t + 1][s + 1]
                case .one(let crossesSlash):
                    matches[t][s] = hasCharacter && (crossesSlash || text[s] != slash) && matches[t + 1][s + 1]
                case .star(let crossesSlash):
                    // Match nothing, or one more character and stay on this star.
                    matches[t][s] = matches[t + 1][s]
                        || (hasCharacter && (crossesSlash || text[s] != slash) && matches[t][s + 1])
                case .directories:
                    // Match nothing, or everything up to and including some later `/`.
                    matches[t][s] = matches[t + 1][s]
                        || (s..<text.count).contains { text[$0] == slash && matches[t + 1][$0 + 1] }
                }
            }
        }
        return matches[0][0]
    }
}
