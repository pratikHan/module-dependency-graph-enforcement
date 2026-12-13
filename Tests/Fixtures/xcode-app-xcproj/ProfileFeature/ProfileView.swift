import Networking  // implicit: ProfileFeature doesn't declare Networking
import SearchFeature
import SwiftUI

public struct ProfileView: View {
    public init() {}
    public var body: some View { Text(APIClient.baseURL) }
}
