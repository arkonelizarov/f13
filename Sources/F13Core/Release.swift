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

/// The newest release, as GitHub describes it.
public struct Release: Equatable, Sendable {
    public let version: Version
    public let zip: URL
    public let size: Int
    /// F13 is under 1 MB, packed or not. Anything far larger is not F13.
    public static let maxSize = 50_000_000

    public init(json: Data) throws {
        struct Asset: Decodable { let name: String; let size: Int; let browser_download_url: URL }
        struct Body: Decodable { let tag_name: String; let assets: [Asset] }
        let body = try JSONDecoder().decode(Body.self, from: json)
        guard let version = Version(body.tag_name), let asset = body.assets.first(where: { $0.name == "F13.zip" }),
              asset.browser_download_url.scheme == "https" else { throw UpdateError("The release has no F13.zip.") }
        guard (1...Self.maxSize).contains(asset.size) else { throw UpdateError("The download has a wrong size.") }
        self.version = version
        zip = asset.browser_download_url
        size = asset.size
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
