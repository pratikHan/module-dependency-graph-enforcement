import CartInterface
import DesignSystem
import Domain
import SwiftUI
import Utilities

public struct HomeScreen: View {
    let featured: [Product]
    let cart: any CartService

    public init(featured: [Product], cart: any CartService) {
        self.featured = featured
        self.cart = cart
    }

    public var body: some View {
        List(featured) { product in
            HStack {
                Text(product.name)
                Spacer()
                PriceLabel(product.price)
            }
            .onTapGesture { Task { await cart.add(product) } }
        }
    }
}
