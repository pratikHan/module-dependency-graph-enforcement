import Domain
import Networking
import SwiftUI

@main
struct MixedApp: App {
    var body: some Scene {
        WindowGroup { Text(User().id) }
    }
}
