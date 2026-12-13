import Foundation
import Utilities

public final class KeyValueStore: @unchecked Sendable {
    public static let shared = KeyValueStore()

    private let defaults = UserDefaults.standard

    public func set(_ value: Int, for key: String) {
        defaults.set(value, forKey: key)
        Log.info("saved \(key)")
    }

    public func integer(for key: String) -> Int {
        defaults.integer(forKey: key)
    }
}
