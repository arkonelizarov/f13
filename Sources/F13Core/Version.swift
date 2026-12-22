import Foundation

/// A release number such as "0.4.0" or a tag such as "v0.4.0".
public struct Version: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]

    public init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (a: Version, b: Version) -> Bool {
        for index in 0..<max(a.parts.count, b.parts.count) {
            let x = index < a.parts.count ? a.parts[index] : 0
            let y = index < b.parts.count ? b.parts[index] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
}

/// A version with its build number, written the way Apple writes it: "1.0.2 (12)". The build number counts every
/// release and only ever goes up.
public struct Build: Equatable, CustomStringConvertible, Sendable {
    public let version: Version
    public let number: Int

    /// Three numbers for the version and a plain whole number above zero for the build, nothing else.
    public init?(version text: String?, number: String?) {
        guard let text, let version = Version(text), version.parts.count == 3, version.description == text,
              let number, let value = Int(number), value > 0, String(value) == number else { return nil }
        self.version = version
        self.number = value
    }

    /// From an app's Info.plist.
    public init?(info: [String: Any]?) {
        self.init(version: info?["CFBundleShortVersionString"] as? String, number: info?["CFBundleVersion"] as? String)
    }

    public var description: String { "\(version) (\(number))" }

    /// Only a build that is newer in both numbers replaces another, so an old build cannot pass for a new one.
    public func replaces(_ old: Build) -> Bool { version > old.version && number > old.number }
}
