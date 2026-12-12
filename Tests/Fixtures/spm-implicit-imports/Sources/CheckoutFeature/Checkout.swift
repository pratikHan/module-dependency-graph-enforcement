import CheckoutInterface
import Networking   // implicit: not declared by CheckoutFeature
import Persistence  // implicit: not declared by CheckoutFeature

public enum Checkout {
    public static func run() {
        _ = CheckoutRequest(client: HTTPClient(store: Store()))
    }
}
