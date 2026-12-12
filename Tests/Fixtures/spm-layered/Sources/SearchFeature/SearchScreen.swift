import DesignSystem
import ProfileInterface
import SearchInterface

public enum SearchScreen {
    public static let title = Theme.prefix + "Search"
    static func open(_ profile: ProfileRouting, _ search: SearchService) {}
}
