import AppKit
import Security
import F13Core

/// Installs new releases from GitHub by itself. A download is used only if it is signed with the
/// same team's Developer ID, notarized by Apple and newer than this copy; otherwise it is ignored.
@MainActor
final class Updater {
    private let repository: String
    private let team: String
    private let bundleID = Bundle.main.bundleIdentifier ?? ""
    private let current = Version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? Version("0")!
    private var isRunning = false
    private var failed: Version?
    private var clearing: Task<Void, Never>?
    private var isEnabled: @MainActor () -> Bool = { false }
    private var canRestart: @MainActor () -> Bool = { false }
    /// What the updater is doing, in a few words, or nil when there is nothing to say.
    var onNote: (String?) -> Void = { _ in }

    init(repository: String, team: String) {
        self.repository = repository
        self.team = team
    }

    /// Checks a minute after launch and then every hour, while `isEnabled` says so.
    func start(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        self.isEnabled = isEnabled
        self.canRestart = canRestart
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while let self {
                await self.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Looks for a newer release right now and installs it.
    /// A version that could not be installed is left alone until F13 restarts or the user asks `again`.
    func check(again: Bool = false) async {
        if again { failed = nil }
        guard !repository.isEmpty, !team.isEmpty, isEnabled(), !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        clearing?.cancel()
        onNote("Checking…")
        do {
            let release = try await latestRelease()
            if release.version == failed { return onNote("Could not update") }
            if current < release.version {
                onNote("Updating to \(release.version)…")
                let app = try await download(release)
                defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
                failed = release.version
                try verify(app, version: release.version)
                // Never while the window is open, and not if auto-update was turned off meanwhile.
                while isEnabled(), !canRestart() { try await Task.sleep(for: .seconds(5)) }
                if isEnabled() {
                    // Checked again, because the download may have been lying there for a while.
                    try verify(app, version: release.version)
                    try install(app)
                }
                failed = nil
                onNote(nil)
                return
            }
            onNote("Up to date · \(current)")
        } catch {
            // Tried again at the next check; nothing the user must do.
            NSLog("F13 update failed: %@", error.localizedDescription)
            onNote("Could not update")
        }
        // The result stays for a moment; a new check does not have to wait for it.
        clearing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.onNote(nil) }
        }
    }

    private struct Release { let version: Version; let zip: URL }

    private func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        // Otherwise an answer up to a minute old may come from the cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub did not answer.") }
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Body: Decodable { let tag_name: String; let assets: [Asset] }
        let body = try JSONDecoder().decode(Body.self, from: data)
        guard let version = Version(body.tag_name),
              let zip = body.assets.first(where: { $0.name == "F13.zip" })?.browser_download_url,
              zip.scheme == "https" else { throw UpdateError("The release has no F13.zip.") }
        return Release(version: version, zip: zip)
    }

    private func download(_ release: Release) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "F13-update-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = folder.appending(path: "F13.app")
        let file = folder.appending(path: "F13.zip")
        do {
            try await Self.save(release.zip, to: file, limit: 50_000_000)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        // Away from the main thread, so the window keeps working meanwhile.
        let status = try await Task.detached {
            defer { try? FileManager.default.removeItem(at: file) }
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", file.path, folder.path]
            try unzip.run()
            unzip.waitUntilExit()
            return unzip.terminationStatus
        }.value
        guard status == 0, FileManager.default.fileExists(atPath: app.path) else {
            try? FileManager.default.removeItem(at: folder)
            throw UpdateError("The download is not a F13 app.")
        }
        return app
    }

    /// Downloads a file, but never more than `limit` bytes, whatever size the server names.
    nonisolated static func save(_ url: URL, to file: URL, limit: Int) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw UpdateError("The download failed.") }
        guard response.expectedContentLength <= Int64(limit) else { throw UpdateError("The download is too large.") }
        try Data().write(to: file)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var buffer = Data(), total = 0
        for try await byte in bytes {
            buffer.append(byte)
            total += 1
            guard total <= limit else { throw UpdateError("The download is too large.") }
            if buffer.count == 65_536 {
                try output.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        try output.write(contentsOf: buffer)
    }

    /// Same identifier, same team, Developer ID, notarized, every nested part intact, and the version
    /// the release promised.
    func verify(_ app: URL, version: Version) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let text = "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(team)\""
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists and notarized"
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw UpdateError("Could not check the download.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw UpdateError("The download is not signed by F13's developer.")
        }
        let found = Self.identity(of: app)
        guard found.id == bundleID, found.version == version else {
            throw UpdateError("The download is not the expected version.")
        }
    }

    /// Read from disk every time. `Bundle` would repeat its first answer for the same path.
    static func identity(of app: URL) -> (id: String?, version: Version?) {
        let info = try? NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"), error: ())
        return (info?["CFBundleIdentifier"] as? String, (info?["CFBundleShortVersionString"] as? String).flatMap { Version($0) })
    }

    /// Swaps the app in place and opens the new copy.
    private func install(_ app: URL) throws {
        let installed = Bundle.main.bundleURL
        _ = try FileManager.default.replaceItemAt(installed, withItemAt: app)
        let reopen = Process()
        reopen.executableURL = URL(filePath: "/bin/sh")
        reopen.arguments = ["-c", "sleep 2; /usr/bin/open \"$0\"", installed.path]
        try reopen.run()
        NSApp.terminate(nil)
    }
}

private struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
