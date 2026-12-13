import Foundation
import Utilities

public struct APIClient: Sendable {
    public let baseURL: URL

    public init(baseURL: URL = URL(string: "https://api.example.com")!) {
        self.baseURL = baseURL
    }

    public func get(_ path: String) async throws -> Data {
        Log.info("GET \(path)")
        return Data()
    }
}
