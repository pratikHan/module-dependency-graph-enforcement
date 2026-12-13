import CartInterface
import CheckoutFeature   // allowed by an exception in strata.yml, for now
import DesignSystem
import Domain
import SwiftUI
import Utilities

public struct CartScreen: View {
    let cart: Cart

    public init(cart: Cart) {
        self.cart = cart
    }

    public var body: some View {
        VStack {
            ForEach(cart.items) { Text($0.name) }
            PriceLabel(cart.total)
            CheckoutButton(total: cart.total)
        }
    }
}
