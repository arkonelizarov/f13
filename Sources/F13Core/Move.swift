import Foundation

/// F13 used to have another identifier, and macOS keeps the settings of each identifier apart.
public enum Move {
    public static let oldID = "com.arkonelizarov.f13"

    /// Brings the settings over once. The old ones are removed only after the new ones were read back, so a failure
    /// loses nothing and the next start tries again.
    public static func settings(from old: String = oldID, to defaults: UserDefaults) {
        guard let found = defaults.persistentDomain(forName: old), !found.isEmpty else { return }
        if !defaults.bool(forKey: "moved") {
            var wanted = found.filter { ["assignments", "autoUpdate"].contains($0.key) }
            switch found["autoLaunch"] as? Bool {
            // Left out, "started" makes F13 turn Auto-launch on as at the very first start.
            case true?: break
            case false?: wanted["started"] = true
            // Version 0.1.1 and earlier did not write it down, and macOS does not tell.
            case nil: wanted["started"] = true; wanted["askAutoLaunch"] = true
            }
            for (key, value) in wanted { defaults.set(value, forKey: key) }
            let isThere = wanted.allSatisfy { ($0.value as AnyObject).isEqual(defaults.object(forKey: $0.key)) }
            guard defaults.synchronize(), isThere else { return NSLog("F13 could not bring its settings over.") }
            defaults.set(true, forKey: "moved")
        }
        defaults.removePersistentDomain(forName: old)
    }
}
