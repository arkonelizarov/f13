import AppKit
import Security
import F13Core

/// Installs new releases from GitHub by itself. A download is used only if it is signed with the
/// same team's Developer ID, notarized by Apple and newer than this copy; otherwise it is ignored.
@MainActor
final class Updater {
    /// Tells the new copy that no person opened it, so its window stays closed.
    static let quietly = "--quietly"
    private let repository: String
    private let team: String
    private let bundleID: String
    /// The app that an update replaces: this one, except in tests.
    private let installed: URL
    private let session: URLSession
    private var isRunning = false
    private var clearing: Task<Void, Never>?
    private var isEnabled: @MainActor () -> Bool = { false }
    private var canRestart: @MainActor () -> Bool = { false }
    /// What the updater is doing, in a few words, or nil when there is nothing to say.
    var onNote: (String?) -> Void = { _ in }

    init(repository: String, team: String, bundleID: String = Bundle.main.bundleIdentifier ?? "",
         installed: URL = Bundle.main.bundleURL, network: URLSessionConfiguration = Updater.network) {
        self.repository = repository
        self.team = team
        self.bundleID = bundleID
        self.installed = installed
        session = URLSession(configuration: network)
    }

    /// Keeps no cache or cookies on the Mac, and gives up on a download that takes longer than ten minutes.
    nonisolated static var network: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        return configuration
    }

    /// Checks a minute after launch and then every hour, while `isEnabled` says so.
    func start(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        allow(isEnabled: isEnabled, canRestart: canRestart)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            while let self {
                await self.check()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func allow(isEnabled: @escaping @MainActor () -> Bool, canRestart: @escaping @MainActor () -> Bool) {
        self.isEnabled = isEnabled
        self.canRestart = canRestart
    }

    /// Looks for a newer release right now and installs it.
    func check() async {
        guard !repository.isEmpty, !team.isEmpty, isEnabled(), !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        clearing?.cancel()
        onNote("Checking…")
        let folder = FileManager.default.temporaryDirectory.appending(path: "F13-update-" + UUID().uuidString)
        defer { Unpack.remove(folder) }
        do {
            let release = try await latestRelease()
            // From the disk, because that is what an update replaces.
            guard let current = Release.build(of: installed) else { throw UpdateError("This copy of F13 is gone.") }
            if current.version < release.version {
                // Also when macOS runs a fresh download from a read-only place.
                guard FileManager.default.isWritableFile(atPath: installed.deletingLastPathComponent().path) else {
                    onNote("Move F13 to Applications to update")
                    return
                }
                onNote("Updating…")
                let app = try await download(release, to: folder)
                let build = try await verify(app, version: release.version, over: current)
                onNote("Updating to \(build)…")
                try await whenUnused(check: { _ = try await verify(app, version: release.version, over: current) }, install: {
                    try install(app)
                    // Quitting skips the usual cleanup.
                    Unpack.remove(folder)
                    NSApp.terminate(nil)
                })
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

    /// Installs once F13 is not in use, or not at all if auto-update is turned off meanwhile.
    func whenUnused(check: () async throws -> Void, install: () throws -> Void) async throws {
        while isEnabled() {
            if canRestart() {
                // Once more, because the wait may have been long: what is installed must be what was checked.
                try await check()
                // That took a moment too, and someone may have opened the window or turned auto-update off.
                if isEnabled(), canRestart() { return try install() }
            }
            try await Task.sleep(for: .seconds(1))
        }
    }

    private func latestRelease() async throws -> Release {
        guard let url = Release.latest(of: repository) else { throw UpdateError("The repository has no address.") }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (bytes, response) = try await ask(request, following: false)
        bytes.task.cancel()
        guard response.statusCode == 302, let location = response.value(forHTTPHeaderField: "Location") else {
            throw UpdateError("GitHub did not answer.")
        }
        return try Release(location: location, repository: repository)
    }

    nonisolated private func ask(_ request: URLRequest, following: Bool) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        var request = request
        // Otherwise an answer up to a minute old may come from a cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        // Packed for the way, the download would have another size than the one promised.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await session.bytes(for: request, delegate: Redirects(areFollowed: following))
        guard let response = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw UpdateError("GitHub did not answer.")
        }
        return (bytes, response)
    }

    /// Off the main thread, like `verify`: both take a while.
    nonisolated func download(_ release: Release, to folder: URL) async throws -> URL {
        let (bytes, response) = try await ask(URLRequest(url: release.zip), following: true)
        // Leaving early, for any reason, also ends the download.
        defer { bytes.task.cancel() }
        guard response.statusCode == 200 else { throw UpdateError("GitHub did not answer.") }
        let size = try Release.size(promised: response.expectedContentLength)
        let zip = try await Data(bytes, limit: size)
        guard zip.count == size else { throw UpdateError("The download failed.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "F13.zip")
        try zip.write(to: file)
        let unpacked = folder.appending(path: "unpacked")
        try await Unpack.zip(file, to: unpacked, maxSize: Release.maxSize)
        guard Release.isAlone("F13.app", in: unpacked), let app = Unpack.app(named: "F13.app", in: unpacked) else {
            throw UpdateError("The download is not an F13 app.")
        }
        return app
    }

    /// Same identifier, same team, Developer ID, notarized, every nested part intact, the version the release
    /// promised, and a build number above the installed one.
    @discardableResult
    nonisolated func verify(_ app: URL, version: Version, over current: Build) async throws -> Build {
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
        guard let build = Release.build(of: app), build.version == version, build.replaces(current) else {
            throw UpdateError("The download is not the expected version.")
        }
        return build
    }

    /// Swaps the app in place and has the new copy opened quietly, once this one is gone.
    func install(_ app: URL) throws {
        _ = try FileManager.default.replaceItemAt(installed, withItemAt: app)
        let reopen = Process()
        reopen.executableURL = URL(filePath: "/bin/sh")
        reopen.arguments = ["-c", Reopen.script(), installed.path, String(ProcessInfo.processInfo.processIdentifier), Self.quietly]
        try reopen.run()
    }
}

/// The address of the newest release is only read, so its redirect is not followed. The download may move, but only to https.
private final class Redirects: NSObject, URLSessionTaskDelegate {
    private let areFollowed: Bool
    init(areFollowed: Bool) { self.areFollowed = areFollowed }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        areFollowed && request.url?.scheme == "https" ? request : nil
    }
}
