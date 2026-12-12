import Domain

public protocol SearchService {
    func search(_ query: String) async throws -> [User]
}
