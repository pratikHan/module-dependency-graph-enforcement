import DesignSystem
import Domain
import Networking
import ProfileFeature   // ROT: should go through ProfileInterface (ProfileRoute).
import SwiftUI
import Utilities

public struct SearchScreen: View {
    @State private var query = ""
    let api: APIClient

    public init(api: APIClient = APIClient()) {
        self.api = api
    }

    public var body: some View {
        NavigationStack {
            TextField("Search", text: $query)
            NavigationLink("Seller profile") {
                ProfileScreen(userID: "seller-42")
            }
        }
        .task(id: query) {
            _ = try? await api.get("/search?q=\(query)")
        }
    }
}
