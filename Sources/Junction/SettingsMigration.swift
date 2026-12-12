import Foundation

/// Junction's bundle ID changed from `com.sagarmohan.junction` to
/// `com.junctionprint.junction` (a neutral, permanent ID for public release).
/// Settings live in UserDefaults under the bundle ID, so on the first launch with the new
/// ID, copy anything saved under the old one. Files in Application Support/Junction
/// don't depend on the bundle ID and stay where they are.
enum SettingsMigration {
    static let oldDomain = "com.sagarmohan.junction"
    private static let doneKey = "settingsMigratedFromOldBundleID"

    /// Call before anything reads UserDefaults. Does nothing after the first run, when
    /// running under the old ID, or when there's nothing to copy (e.g. in the sandbox).
    static func run() {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != oldDomain,
              !defaults.bool(forKey: doneKey) else { return }
        defer { defaults.set(true, forKey: doneKey) }
        guard let old = defaults.persistentDomain(forName: oldDomain), !old.isEmpty else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
