import Domain
import Foundation

public struct APIClient {
    public func fetchUser(id: String) async throws -> User { User(id: id) }
}
