import Foundation
import Persistence   // ROT: the domain saves itself, so it depends on the data layer.
import Utilities

public struct Cart: Sendable {
    public private(set) var items: [Product] = []

    public init() {}

    public var total: Decimal {
        items.reduce(0) { $0 + $1.price }
    }

    public mutating func add(_ product: Product) {
        items.append(product)
        KeyValueStore.shared.set(items.count, for: "cart.count")
    }
}
