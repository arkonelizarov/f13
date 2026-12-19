import Foundation

extension Data {
    /// Collects an answer from the network and stops as soon as it is longer than it may be.
    public init<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws where Bytes.Element == UInt8 {
        self.init()
        for try await byte in bytes {
            guard count < limit else { throw UpdateError("The answer is too long.") }
            append(byte)
        }
    }
}

/// The newest release on GitHub. Its web address is used and not `api.github.com`, which allows only 60 questions an
/// hour from one internet address, shared by every app and person behind it.
public struct Release: Equatable, Sendable {
    public let version: Version
    public let zip: URL
    /// F13 is under 1 MB, packed or not. Anything far larger is not F13.
    public static let maxSize = 50_000_000

    /// GitHub answers this address with a redirect to the newest release.
    public static func latest(of repository: String) -> URL? { URL(string: "https://github.com/\(repository)/releases/latest") }

    /// Takes only the version from where the redirect leads, and only if the rest is exactly as expected.
    public init(location: String, repository: String) throws {
        let page = "https://github.com/\(repository)/releases/"
        guard location.hasPrefix(page + "tag/v") else { throw UpdateError("GitHub named no release.") }
        let text = String(location.dropFirst((page + "tag/v").count))
        // Written back the same, so nothing like "+1" or "01" gets through.
        guard let version = Version(text), version.parts.count == 3, version.description == text,
              let zip = URL(string: page + "download/v\(version)/F13.zip") else { throw UpdateError("GitHub named no version.") }
        self.version = version
        self.zip = zip
    }

    /// The size GitHub promises, before anything is loaded. Below zero if it promised none.
    public static func size(promised: Int64) throws -> Int {
        guard (1...Int64(maxSize)).contains(promised) else { throw UpdateError("The download has a wrong size.") }
        return Int(promised)
    }

    public static func version(of app: URL) -> Version? { text("CFBundleShortVersionString", of: app).flatMap(Version.init) }
    public static func identifier(of app: URL) -> String? { text("CFBundleIdentifier", of: app) }

    /// Read from the disk every time. `Bundle` remembers its first answer for a path.
    private static func text(_ key: String, of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return info[key] as? String
    }
}

/// Why an update was not installed. Goes to the log only.
public struct UpdateError: LocalizedError {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}
