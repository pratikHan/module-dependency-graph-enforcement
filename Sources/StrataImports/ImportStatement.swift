/// One `import` declaration found in a source file.
public struct ImportStatement: Hashable, Sendable, Codable {
    /// The imported module: the first component of the import path, so
    /// `import struct Foo.Bar` and `import Foo.Submodule` both import `Foo`.
    public var module: String
    /// 1-based line of the `import` keyword.
    public var line: Int
    /// Attribute names without `@` or arguments, sorted, e.g. `["_exported", "testable"]`.
    public var attributes: [String]
    /// Swift 6 access-level import: `public`, `package`, `internal`, `fileprivate` or `private`.
    public var accessLevel: String?
    /// The declaration kind of a scoped import: `struct` in `import struct Foo.Bar`.
    public var kind: String?
    /// Inside an `#if` block, such as `#if canImport(UIKit)`, so only some builds import it.
    public var isConditional: Bool

    public init(
        module: String,
        line: Int,
        attributes: [String] = [],
        accessLevel: String? = nil,
        kind: String? = nil,
        isConditional: Bool = false
    ) {
        self.module = module
        self.line = line
        self.attributes = Array(Set(attributes)).sorted()
        self.accessLevel = accessLevel
        self.kind = kind
        self.isConditional = isConditional
    }

    /// `@_exported import`: modules importing this file's module also see `module`.
    public var isExported: Bool { attributes.contains("_exported") }

    /// `@testable import`: typically from test targets.
    public var isTestable: Bool { attributes.contains("testable") }
}
