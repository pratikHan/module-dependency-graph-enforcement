import SwiftUI
import Utilities

public struct PriceLabel: View {
    let amount: Decimal

    public init(_ amount: Decimal) {
        self.amount = amount
    }

    public var body: some View {
        Text(amount.formattedPrice)
            .font(.headline.monospacedDigit())
    }
}
