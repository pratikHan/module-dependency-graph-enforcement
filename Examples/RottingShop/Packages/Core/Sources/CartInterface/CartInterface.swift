import Domain

/// What other features may know about the cart.
public protocol CartService: Sendable {
    func add(_ product: Product) async
    func itemCount() async -> Int
}
