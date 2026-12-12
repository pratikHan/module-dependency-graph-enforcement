/// A node in the module graph: one Swift module, such as an SPM target, an Xcode target,
/// a remote package product or a system framework.
///
/// Swift module names are unique within a build, so the name is the module's identity.
public struct Module: Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable {
        case library
        case executable
        case test
        case macro
        case plugin
        case unknown
    }

    /// Where a module comes from (FR-5).
    public enum Origin: String, Hashable, Sendable, Codable {
        /// Defined in the repository being analyzed.
        case firstParty
        /// Comes from a remote SPM package or a prebuilt binary.
        case externalPackage
        /// An SDK framework such as `UIKit` or `Foundation`.
        case system
        /// Only seen as a dependency or import so far, not yet classified.
        case unknown
    }

    public var name: String
    public var kind: Kind
    public var origin: Origin
    /// Directory of the module's sources, relative to the repository root.
    public var path: String?
    public var tags: Set<String>

    public init(
        name: String,
        kind: Kind = .unknown,
        origin: Origin = .unknown,
        path: String? = nil,
        tags: Set<String> = []
    ) {
        self.name = name
        self.kind = kind
        self.origin = origin
        self.path = path
        self.tags = tags
    }

    public var isFirstParty: Bool { origin == .firstParty }

    /// Combines what two extractors know about the same module.
    /// Known values in `other` win over unknown ones; tags are unioned.
    func merged(with other: Module) -> Module {
        Module(
            name: name,
            kind: other.kind != .unknown ? other.kind : kind,
            origin: other.origin != .unknown ? other.origin : origin,
            path: other.path ?? path,
            tags: tags.union(other.tags)
        )
    }
}
