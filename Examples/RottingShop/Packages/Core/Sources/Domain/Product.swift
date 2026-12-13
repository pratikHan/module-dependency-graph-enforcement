import Foundation
import SwiftUI       // ROT: a UI framework in the domain layer, for one Color.
import Utilities

public struct Product: Identifiable, Hashable, Sendable {
    public let id: Identifier<Product>
    public var name: String
    public var price: Decimal
    public var tint: Color

    public init(id: String, name: String, price: Decimal, tint: Color = .accentColor) {
        self.id = Identifier(id)
        self.name = name
        self.price = price
        self.tint = tint
    }
}
