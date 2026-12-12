import Networking

public struct CheckoutRequest {
    public let client: HTTPClient
    public init(client: HTTPClient) { self.client = client }
}
