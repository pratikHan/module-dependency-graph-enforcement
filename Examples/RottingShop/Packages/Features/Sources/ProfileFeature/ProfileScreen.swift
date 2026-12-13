import DesignSystem
import Domain
import ProfileInterface
import SwiftUI
import Utilities

public struct ProfileScreen: View {
    let userID: String

    public init(userID: String) {
        self.userID = userID
    }

    public init(route: ProfileRoute) {
        self.init(userID: route.userID)
    }

    public var body: some View {
        Text("Profile \(userID)")
    }
}
