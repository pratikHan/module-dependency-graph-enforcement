import Foundation

/// Locates the fixture repositories under `Tests/Fixtures`.
public enum Fixtures {
    public static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // StrataTestSupport
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent() // package root
        .appendingPathComponent("Tests/Fixtures", isDirectory: true)

    public static func url(_ name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }
}
