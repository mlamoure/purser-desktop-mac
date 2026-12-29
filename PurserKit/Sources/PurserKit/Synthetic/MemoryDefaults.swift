import Foundation

/// Preferences that are gone with the object. Those of a name are one file for everything the
/// person runs, so two test runs at the same time would change each other's, and each run would
/// leave its files in the person's Library.
public final class MemoryDefaults: UserDefaults {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    public init() { super.init(suiteName: nil)! }

    public override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    public override func set(_ value: Any?, forKey key: String) {
        lock.withLock { values[key] = value }
    }
    public override func removeObject(forKey key: String) { set(nil, forKey: key) }
    /// The same under every name: there is nothing else in them.
    public override func persistentDomain(forName domainName: String) -> [String: Any]? {
        lock.withLock { values }
    }
    /// All that is in them, for a test that looks for what must not be.
    public override func dictionaryRepresentation() -> [String: Any] { lock.withLock { values } }

    /// Preferences for made-up data: kept under a name by the app, so that they outlive a launch,
    /// and in memory by a test.
    static func named(_ name: String) -> UserDefaults {
        let isApp = Bundle.main.bundleIdentifier?.hasPrefix("io.github.mlamoure.Purser") == true
        return isApp ? UserDefaults(suiteName: name) ?? .standard : MemoryDefaults()
    }
}
