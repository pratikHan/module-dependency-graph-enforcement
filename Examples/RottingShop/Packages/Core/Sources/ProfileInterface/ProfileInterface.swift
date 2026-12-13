import Domain

/// What other features may know about the signed-in user.
public protocol ProfileService: Sendable {
    func displayName() async -> String
}

public struct ProfileRoute: Hashable, Sendable {
    public let userID: String
    public init(userID: String) { self.userID = userID }
}
