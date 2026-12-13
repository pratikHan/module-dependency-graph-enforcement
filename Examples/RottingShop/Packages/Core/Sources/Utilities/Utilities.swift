import Foundation

// Everything ends up in Utilities sooner or later. Strata's `limits` rule notices
// when "everything" gets too big.

public enum Log {
    public static func info(_ message: String) {
        print("[info] \(message)")
    }
}

public extension Decimal {
    var formattedPrice: String {
        "$" + NSDecimalNumber(decimal: self).stringValue
    }
}

public struct Identifier<Tag>: Hashable, Sendable {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
}
