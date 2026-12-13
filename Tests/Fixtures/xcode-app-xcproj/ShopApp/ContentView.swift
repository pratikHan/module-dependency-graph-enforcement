import ProfileFeature
import SearchFeature
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            SearchView()
            ProfileView()
        }
    }
}
