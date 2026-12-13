import DesignSystem
import Domain
import Foundation
import Networking   // ROT: imported, but not declared in Package.swift.
import SwiftUI
import Utilities

public struct CheckoutButton: View {
    let total: Decimal

    public init(total: Decimal) {
        self.total = total
    }

    public var body: some View {
        Button("Pay \(total.formattedPrice)") {
            Task { _ = try? await APIClient().get("/checkout") }
        }
    }
}
