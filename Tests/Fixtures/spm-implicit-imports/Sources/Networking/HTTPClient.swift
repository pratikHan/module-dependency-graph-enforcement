import Persistence

public struct HTTPClient {
    public let store: Store
    public init(store: Store) { self.store = store }
}
