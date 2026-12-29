import XCTest
@testable import F13Core

/// Every way `update` and `check_for_update` can end, with a made-up Mac and GitHub.
@MainActor
final class ClaudeUpdateTests: XCTestCase {
    private var installed = Build(version: "1.0.1", number: "8")
    private var latest: Result<Release, Error> = .success(ClaudeUpdateTests.release("1.1.0"))
    private var downloaded = Build(version: "1.1.0", number: "9")!
    private var asked = 0
    private var open = false
    private var allowed = true
    private var signatureFits = true
    private var replaced = 0
    private var cleaned = 0
    private var onReplace: () -> Void = {}
    private var onAsk: () -> Void = {}
    private var fetchError: Error?

    static func release(_ version: String) -> Release {
        try! Release(location: "https://github.com/o/r/releases/tag/v\(version)", repository: "o/r")
    }

    private func updates(isSet: Bool = true, canReplace: Bool = true) -> ClaudeUpdate {
        ClaudeUpdate(ClaudeUpdate.World(
            isSet: isSet,
            installed: { [unowned self] in installed },
            latest: { [unowned self] in asked += 1; return try latest.get() },
            canReplace: { canReplace },
            isAppOpen: { [unowned self] in open },
            isAllowed: { [unowned self] in allowed },
            askApp: { [unowned self] in onAsk() },
            fetch: { [unowned self] _ in
                if let fetchError { throw fetchError }
                return URL(filePath: "/tmp/new/F13.app")
            },
            verify: { [unowned self] _, release, current in
                guard signatureFits else { throw UpdateError("The download is not signed by F13's developer.") }
                guard downloaded.version == release.version, downloaded.replaces(current) else { throw UpdateError("The download is not the expected version.") }
                return downloaded
            },
            replace: { [unowned self] _, check in
                onReplace()
                try check()
                replaced += 1
                installed = downloaded
            },
            isInstalledSigned: { true },
            cleanUp: { [unowned self] in cleaned += 1 }), appWait: .milliseconds(500))
    }

    private func state(_ result: MCPResult) -> String? { result.content["state"]?.string }
    private let call = MCPCall(stopped: { false })

    func testSaysWhenNothingIsNewer() async {
        latest = .success(Self.release("1.0.1"))
        let updates = updates()
        let check = await updates.check(call)
        XCTAssertEqual(check.content, ["state": .string("up_to_date"), "installed": .string("1.0.1 (8)"), "latest": .string("1.0.1")])
        do { let value = state(await updates.update(call)); XCTAssertEqual(value, "up_to_date") }
        XCTAssertEqual(replaced, 0)
        XCTAssertEqual(asked, 1, "GitHub is asked at most once a minute")
    }

    /// Before the download only the version is known; afterwards the build number too.
    func testInstallsWhenF13IsClosed() async {
        let updates = updates()
        let check = await updates.check(call)
        XCTAssertEqual(check.content, ["state": .string("available"), "installed": .string("1.0.1 (8)"), "latest": .string("1.1.0")])
        let result = await updates.update(call)
        XCTAssertEqual(state(result), "installed")
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.content["installed"], .string("1.1.0 (9)"))
        XCTAssertEqual(result.content["latest"], .string("1.1.0 (9)"))
        XCTAssertEqual(replaced, 1)
        XCTAssertEqual(cleaned, 1)
    }

    func testRefusesAWrongSignatureAndAnOldBuild() async {
        signatureFits = false
        do { let value = await updates().update(call); XCTAssertEqual(state(value), "failed"); XCTAssertTrue(value.isError) }
        signatureFits = true
        // A new version number on an old build: an old build passed off as a new one.
        downloaded = Build(version: "1.1.0", number: "8")!
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "failed") }
        XCTAssertEqual(replaced, 0)
        XCTAssertEqual(installed?.description, "1.0.1 (8)")
        XCTAssertEqual(cleaned, 2, "the download is removed")
    }

    func testFailsWithoutGitHubOrADownload() async {
        latest = .failure(UpdateError("No network."))
        do { let value = await updates().update(call); XCTAssertEqual(state(value), "failed"); XCTAssertTrue(value.isError) }
        latest = .success(Self.release("1.1.0"))
        fetchError = UpdateError("The download broke off.")
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "failed") }
        do { let value = state(await updates(canReplace: false).update(call)); XCTAssertEqual(value, "failed") }
        do { let value = state(await updates(isSet: false).check(call)); XCTAssertEqual(value, "failed") }
        installed = nil
        do { let value = state(await updates().check(call)); XCTAssertEqual(value, "failed") }
        XCTAssertEqual(replaced, 0)
    }

    /// Open, the app installs it itself. Busy, it waits, and Claude is told so.
    func testAsksTheOpenApp() async {
        open = true
        var asks = 0
        onAsk = { asks += 1 }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "waiting") }
        // The app installs it while Claude waits.
        onAsk = { [unowned self] in asks += 1; installed = downloaded }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "installed") }
        XCTAssertEqual(asks, 2)
        XCTAssertEqual(replaced, 0, "this program never replaces an open app")
    }

    /// Under the lock, right before replacing, everything is looked at again.
    func testChecksAgainRightBeforeReplacing() async {
        onReplace = { [unowned self] in allowed = false }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "failed") }
        allowed = true
        let stopped = MCPCall(stopped: { true })
        onReplace = {}
        do { let value = state(await updates().update(stopped)); XCTAssertEqual(value, "failed") }
        // Opened while the lock was waited for: the app is asked instead.
        onReplace = { [unowned self] in open = true }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "waiting") }
        open = false
        // Another program installed it meanwhile.
        onReplace = { [unowned self] in installed = downloaded }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "installed") }
        installed = Build(version: "1.0.1", number: "8")
        onReplace = { [unowned self] in installed = Build(version: "1.2.0", number: "10") }
        do { let value = state(await updates().update(call)); XCTAssertEqual(value, "failed") }
        XCTAssertEqual(replaced, 0)
    }
}

@MainActor
final class ClaudeAccessTests: XCTestCase {
    func testOnlyARealYesTurnsAccessOn() {
        XCTAssertTrue(ClaudeAccess.isOn(true))
        XCTAssertTrue(ClaudeAccess.isOn(kCFBooleanTrue))
        for value: Any? in [nil, false, 1, NSNumber(value: 1), "true", "YES", Data([1]), [true], ["on": true]] {
            XCTAssertFalse(ClaudeAccess.isOn(value), "\(String(describing: value))")
        }
        // A setting that was never written.
        XCTAssertFalse(ClaudeAccess.isOn(bundleID: "co.example.never-\(UUID().uuidString)"))
    }

    /// Read from the disk at every call, so turning it off in the window counts at once.
    func testIsReadAgainEveryTime() throws {
        let name = "co.example.access-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(ClaudeAccess.isOn(bundleID: name))
        defaults.set(true, forKey: ClaudeAccess.key)
        XCTAssertTrue(ClaudeAccess.isOn(bundleID: name))
        defaults.set("yes", forKey: ClaudeAccess.key)
        XCTAssertFalse(ClaudeAccess.isOn(bundleID: name), "a damaged setting is off")
        defaults.set(false, forKey: ClaudeAccess.key)
        XCTAssertFalse(ClaudeAccess.isOn(bundleID: name))
    }

    func testTheHintShowsUntilTheHelpIsOpenedOrAccessIsTurnedOff() throws {
        let name = "co.example.hint-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let hint = ConnectHint(defaults)
        XCTAssertFalse(hint.isShown(accessOn: false), "never while access is off")
        hint.accessChanged()
        XCTAssertTrue(hint.isShown(accessOn: true))
        // At every opening of the window, still.
        XCTAssertTrue(ConnectHint(defaults).isShown(accessOn: true))
        hint.helpShown()
        XCTAssertFalse(hint.isShown(accessOn: true))
        // Turned off and on again: back.
        hint.accessChanged()
        XCTAssertFalse(hint.isShown(accessOn: false))
        hint.accessChanged()
        XCTAssertTrue(hint.isShown(accessOn: true))
        XCTAssertEqual(ConnectHint.help.absoluteString, "https://superdone.co/f13#claude")
        XCTAssertEqual(ConnectHint.title, "Now connect Claude to F13")
        XCTAssertEqual(ConnectHint.button, "Show How")
    }

    /// The tools that Claude sees are the ones in `docs/mcp-tools.json`, which a review reads.
    func testToolsMatchTheirFile() throws {
        let tools = F13Tools.tools(check: { _ in .message("", isError: false) }, update: { _ in .message("", isError: false) })
        let made = MCPServer(F13Tools.app(version: "", tools: tools, isAllowed: { true }, replacedBy: { nil })).toolsFile() + Data([0x0A])
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/mcp-tools.json")
        XCTAssertEqual(String(decoding: made, as: UTF8.self), try String(contentsOf: file, encoding: .utf8))
        for tool in tools {
            XCTAssertLessThanOrEqual(tool.description.count, 500)
            XCTAssertNotNil(tool.name.range(of: "^[a-z_]{1,40}$", options: .regularExpression))
            XCTAssertTrue(tool.arguments.isEmpty, "no address, version or file")
        }
        XCTAssertEqual(tools.map(\.name), ["check_for_update", "update"])
        XCTAssertTrue(F13Tools.instructions.hasPrefix("Checks for and installs updates of the F13 app"))
    }

    /// The lock is a file in the person's own folder, not the program, which any user of the Mac can open.
    func testOneUpdateAtATime() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "F13Tests-\(UUID().uuidString).lock")
        defer { try? FileManager.default.removeItem(at: file) }
        var first: FileLock? = try XCTUnwrap(FileLock(file))
        XCTAssertNil(FileLock(file, waiting: .milliseconds(100)), "held by the first")
        first = nil
        XCTAssertNotNil(FileLock(file, waiting: .milliseconds(100)), "let go")
        _ = first
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertTrue(FileLock.updates(bundleID: "co.superdone.f13").path.hasSuffix("/Library/Application Support/co.superdone.f13/update.lock"))
    }
}
