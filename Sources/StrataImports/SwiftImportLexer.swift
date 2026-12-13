/// Finds `import` declarations in Swift source without a full parser.
///
/// It's a single pass over the UTF-8 bytes that understands just enough Swift to never be
/// fooled: comments (including nested block comments), string literals (multi-line, raw,
/// and with interpolations that contain more strings), `#if` blocks, attributes and
/// bracket nesting. Imports are only valid at the top level of a file, so an `import`
/// keyword only counts at the start of a declaration outside any brackets.
enum SwiftImportLexer {
    static func imports(in source: [UInt8]) -> [ImportStatement] {
        var lexer = Lexer(bytes: source)
        lexer.scanCode(untilClosingParenthesis: false)
        return lexer.imports
    }
}

private let accessModifiers: Set<String> = ["public", "package", "internal", "fileprivate", "private", "open"]
private let importKinds: Set<String> = ["typealias", "struct", "class", "enum", "protocol", "let", "var", "func"]

private extension UInt8 {
    static let newline = UInt8(ascii: "\n")
    static let quote = UInt8(ascii: "\"")
    static let hash = UInt8(ascii: "#")
    static let slash = UInt8(ascii: "/")
    static let star = UInt8(ascii: "*")
    static let backslash = UInt8(ascii: "\\")
    static let backtick = UInt8(ascii: "`")
    static let openParen = UInt8(ascii: "(")
    static let closeParen = UInt8(ascii: ")")

    var isIdentifierStart: Bool {
        (self >= UInt8(ascii: "a") && self <= UInt8(ascii: "z"))
            || (self >= UInt8(ascii: "A") && self <= UInt8(ascii: "Z"))
            || self == UInt8(ascii: "_") || self == UInt8(ascii: "$")
            || self >= 0x80  // any non-ASCII byte: part of a Unicode identifier
    }

    var isIdentifierCharacter: Bool {
        isIdentifierStart || (self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9"))
    }

    var isHorizontalSpace: Bool {
        self == UInt8(ascii: " ") || self == UInt8(ascii: "\t") || self == UInt8(ascii: "\r")
    }
}

private struct Lexer {
    let bytes: [UInt8]
    var position = 0
    var line = 1
    var imports: [ImportStatement] = []

    /// Depth of `(`, `[` and `{`. Imports only exist at depth 0.
    var nesting = 0
    /// Depth of `#if` blocks.
    var conditionalDepth = 0

    /// True at the start of a declaration: start of file, after a newline or `;`.
    /// Attributes and access modifiers keep it true; any other token ends it.
    var atDeclarationStart = true
    var pendingAttributes: [String] = []
    var pendingAccessLevel: String?

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    func peek(_ offset: Int = 0) -> UInt8? {
        position + offset < bytes.count ? bytes[position + offset] : nil
    }

    // MARK: - Code

    /// Lexes code until the end of input, or, when scanning an interpolation `\( … )` or
    /// attribute arguments, until the parenthesis that closes it.
    mutating func scanCode(untilClosingParenthesis: Bool) {
        var localDepth = 0
        while let byte = peek() {
            switch byte {
            case .newline:
                line += 1
                position += 1
                atDeclarationStart = true

            case _ where byte.isHorizontalSpace:
                position += 1

            case .slash where peek(1) == .slash:
                skipLineComment()

            case .slash where peek(1) == .star:
                skipBlockComment()

            case .quote:
                skipString(hashes: 0)
                endDeclaration()

            case .hash:
                scanHash()

            case UInt8(ascii: "@"):
                scanAttribute()

            case .backtick:
                _ = readBacktickedIdentifier()
                endDeclaration()

            case .openParen, UInt8(ascii: "["), UInt8(ascii: "{"):
                nesting += 1
                localDepth += 1
                position += 1
                endDeclaration()

            case .closeParen, UInt8(ascii: "]"), UInt8(ascii: "}"):
                position += 1
                if untilClosingParenthesis && localDepth == 0 && byte == .closeParen {
                    return
                }
                nesting = max(0, nesting - 1)
                localDepth -= 1
                endDeclaration()

            case UInt8(ascii: ";"):
                position += 1
                endDeclaration()
                atDeclarationStart = true

            case _ where byte.isIdentifierStart:
                handleWord(readIdentifier())

            default:
                position += 1
                endDeclaration()
            }
        }
    }

    mutating func endDeclaration() {
        atDeclarationStart = false
        pendingAttributes.removeAll()
        pendingAccessLevel = nil
    }

    mutating func handleWord(_ word: String) {
        if atDeclarationStart && nesting == 0 {
            if accessModifiers.contains(word) {
                pendingAccessLevel = word
                return
            }
            if word == "import" {
                scanImportPath()
                return
            }
        }
        endDeclaration()
    }

    /// After `import`: an optional kind keyword, then the module path.
    mutating func scanImportPath() {
        let importLine = line
        skipTrivia()
        guard var module = readName() else {
            endDeclaration()
            return
        }
        var kind: String?
        if importKinds.contains(module) {
            skipTrivia()
            if let name = readName() {
                kind = module
                module = name
            }
        }
        imports.append(ImportStatement(
            module: module,
            line: importLine,
            attributes: pendingAttributes,
            accessLevel: pendingAccessLevel,
            kind: kind,
            isConditional: conditionalDepth > 0
        ))
        // The rest of the path (`.Submodule`) is lexed as ordinary tokens.
        endDeclaration()
    }

    /// `@name` or `@name(arguments)`.
    mutating func scanAttribute() {
        position += 1
        let name = readIdentifier()
        if peek() == .openParen {
            position += 1
            withSavedDeclarationState { $0.scanCode(untilClosingParenthesis: true) }
        }
        if atDeclarationStart && nesting == 0 && !name.isEmpty {
            pendingAttributes.append(name)
        } else {
            endDeclaration()
        }
    }

    /// `#if` and friends, raw strings `#"…"#`, regex literals `#/…/#`, or macros like `#selector`.
    mutating func scanHash() {
        var hashes = 0
        while peek(hashes) == .hash {
            hashes += 1
        }
        switch peek(hashes) {
        case .quote?:
            position += hashes
            skipString(hashes: hashes)
        case .slash?:
            position += hashes
            skipRegexLiteral(hashes: hashes)
        case let next? where hashes == 1 && next.isIdentifierStart:
            position += 1
            switch readIdentifier() {
            case "if": conditionalDepth += 1
            case "endif": conditionalDepth = max(0, conditionalDepth - 1)
            default: break  // #elseif, #else, #warning, #selector, …
            }
        default:
            position += hashes
        }
        endDeclaration()
    }

    // MARK: - Identifiers

    mutating func readIdentifier() -> String {
        let start = position
        while let byte = peek(), byte.isIdentifierCharacter {
            position += 1
        }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// `` `name` `` → "name".
    mutating func readBacktickedIdentifier() -> String {
        position += 1
        let start = position
        while let byte = peek(), byte != .backtick, byte != .newline {
            position += 1
        }
        let name = String(decoding: bytes[start..<position], as: UTF8.self)
        if peek() == .backtick { position += 1 }
        return name
    }

    /// An identifier or backticked identifier, or nil if neither comes next.
    mutating func readName() -> String? {
        guard let byte = peek() else { return nil }
        if byte == .backtick { return readBacktickedIdentifier() }
        return byte.isIdentifierStart ? readIdentifier() : nil
    }

    // MARK: - Trivia

    /// Skips whitespace, newlines and comments.
    mutating func skipTrivia() {
        while let byte = peek() {
            if byte == .newline {
                line += 1
                position += 1
            } else if byte.isHorizontalSpace {
                position += 1
            } else if byte == .slash && peek(1) == .slash {
                skipLineComment()
            } else if byte == .slash && peek(1) == .star {
                skipBlockComment()
            } else {
                return
            }
        }
    }

    /// Stops before the newline, so the caller still sees the end of the line.
    mutating func skipLineComment() {
        while let byte = peek(), byte != .newline {
            position += 1
        }
    }

    /// Swift block comments nest: `/* a /* b */ still a comment */`.
    mutating func skipBlockComment() {
        position += 2
        var depth = 1
        while let byte = peek(), depth > 0 {
            if byte == .slash && peek(1) == .star {
                depth += 1
                position += 2
            } else if byte == .star && peek(1) == .slash {
                depth -= 1
                position += 2
            } else {
                if byte == .newline { line += 1 }
                position += 1
            }
        }
    }

    // MARK: - Literals

    /// Skips a string literal starting at its opening quote. `hashes` is the number of `#`
    /// before the quote: a raw string `##"…"##` only ends at a quote followed by as many
    /// `#`, and only `\##(` starts an interpolation in it.
    mutating func skipString(hashes: Int) {
        let isMultiline = peek(1) == .quote && peek(2) == .quote
        position += isMultiline ? 3 : 1

        while let byte = peek() {
            if byte == .backslash && hashesFollow(at: 1, count: hashes) {
                position += 1 + hashes
                if peek() == .openParen {
                    position += 1
                    // An interpolation is code, and may contain its own strings and parentheses.
                    withSavedDeclarationState { $0.scanCode(untilClosingParenthesis: true) }
                } else if let escaped = peek() {
                    if escaped == .newline { line += 1 }
                    position += 1  // so `\"` doesn't end the string
                }
                continue
            }
            if byte == .newline {
                // A single-line string can't span lines: it's unterminated. Recover here.
                if !isMultiline { return }
                line += 1
            } else if byte == .quote {
                if isMultiline {
                    if peek(1) == .quote && peek(2) == .quote && hashesFollow(at: 3, count: hashes) {
                        position += 3 + hashes
                        return
                    }
                } else if hashesFollow(at: 1, count: hashes) {
                    position += 1 + hashes
                    return
                }
            }
            position += 1
        }
    }

    /// Skips an extended regex literal `#/…/#`, starting at the `/`.
    mutating func skipRegexLiteral(hashes: Int) {
        position += 1
        while let byte = peek() {
            if byte == .slash && hashesFollow(at: 1, count: hashes) {
                position += 1 + hashes
                return
            }
            if byte == .newline { line += 1 }
            position += 1
        }
    }

    func hashesFollow(at offset: Int, count: Int) -> Bool {
        (0..<count).allSatisfy { peek(offset + $0) == .hash }
    }

    /// Runs `body` (which lexes a nested region) without letting it disturb the
    /// declaration currently being built, e.g. the attributes collected so far.
    mutating func withSavedDeclarationState(_ body: (inout Lexer) -> Void) {
        let saved = (atDeclarationStart, pendingAttributes, pendingAccessLevel)
        body(&self)
        (atDeclarationStart, pendingAttributes, pendingAccessLevel) = saved
    }
}
