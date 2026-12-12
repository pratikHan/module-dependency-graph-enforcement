/// The parts of `swift package dump-package` output that Strata needs.
///
/// `dump-package` encodes Swift enums as `{"caseName": [associated values…]}`, so several
/// types below decode by hand. Unknown fields are ignored, which keeps decoding working
/// across toolchain versions.
public struct PackageManifest: Decodable, Sendable, Equatable {
    public var name: String
    public var dependencies: [PackageDependency]
    public var products: [Product]
    public var targets: [Target]

    public init(name: String, dependencies: [PackageDependency] = [], products: [Product] = [], targets: [Target] = []) {
        self.name = name
        self.dependencies = dependencies
        self.products = products
        self.targets = targets
    }

    /// An entry of `Package(dependencies:)`.
    public struct PackageDependency: Decodable, Sendable, Equatable {
        public enum Location: Sendable, Equatable {
            /// `.package(path:)`, with the absolute path SwiftPM resolved.
            case fileSystem(path: String)
            /// `.package(url:)` or `.package(id:)`.
            case remote
        }

        /// SwiftPM's identity: the lowercased last path component, e.g. "swift-collections".
        public var identity: String
        public var location: Location

        public init(identity: String, location: Location) {
            self.identity = identity
            self.location = location
        }

        private struct Details: Decodable {
            var identity: String
            var path: String?
        }

        // {"fileSystem": [{"identity": …, "path": …}]} or {"sourceControl": [{…}]} or {"registry": [{…}]}
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: AnyKey.self)
            guard let key = container.allKeys.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Empty package dependency"))
            }
            var values = try container.nestedUnkeyedContainer(forKey: key)
            let details = try values.decode(Details.self)
            identity = details.identity
            if key.stringValue == "fileSystem", let path = details.path {
                location = .fileSystem(path: path)
            } else {
                location = .remote
            }
        }
    }

    public struct Product: Decodable, Sendable, Equatable {
        public var name: String
        public var targets: [String]

        public init(name: String, targets: [String]) {
            self.name = name
            self.targets = targets
        }
    }

    public struct Target: Decodable, Sendable, Equatable {
        public enum Kind: String, Decodable, Sendable {
            case regular, executable, test, macro, plugin, binary, system
        }

        public var name: String
        public var kind: Kind
        /// Explicit `path:` argument. Nil means SwiftPM's default location.
        public var path: String?
        public var exclude: [String]
        public var sources: [String]?
        public var dependencies: [TargetDependency]

        public init(
            name: String,
            kind: Kind = .regular,
            path: String? = nil,
            exclude: [String] = [],
            sources: [String]? = nil,
            dependencies: [TargetDependency] = []
        ) {
            self.name = name
            self.kind = kind
            self.path = path
            self.exclude = exclude
            self.sources = sources
            self.dependencies = dependencies
        }

        private enum CodingKeys: String, CodingKey {
            case name, type, path, exclude, sources, dependencies
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            // Treat target kinds added by future toolchains like regular targets.
            kind = Kind(rawValue: try container.decode(String.self, forKey: .type)) ?? .regular
            path = try container.decodeIfPresent(String.self, forKey: .path)
            exclude = try container.decodeIfPresent([String].self, forKey: .exclude) ?? []
            sources = try container.decodeIfPresent([String].self, forKey: .sources)
            dependencies = try container.decodeIfPresent([TargetDependency].self, forKey: .dependencies) ?? []
        }
    }

    /// An entry of a target's `dependencies:`.
    public enum TargetDependency: Decodable, Sendable, Equatable {
        /// `"Name"`: a target in the same package, or a product of a dependency.
        case byName(String)
        /// `.target(name:)`
        case target(String)
        /// `.product(name:package:)`
        case product(name: String, package: String?)

        // {"byName": ["Name", condition]}, {"target": ["Name", condition]},
        // {"product": ["Name", "package", moduleAliases, condition]}
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: AnyKey.self)
            guard let key = container.allKeys.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Empty target dependency"))
            }
            var values = try container.nestedUnkeyedContainer(forKey: key)
            let name = try values.decode(String.self)
            switch key.stringValue {
            case "target":
                self = .target(name)
            case "product":
                self = .product(name: name, package: try values.decodeIfPresent(String.self))
            default:
                self = .byName(name)
            }
        }
    }
}

/// A coding key for JSON objects whose keys are enum case names.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}
