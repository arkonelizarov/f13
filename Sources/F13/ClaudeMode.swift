import AppKit
import F13Core

/// F13 as Claude starts it, with `--mcp`: no icon, no window, no model of the app. It never sets keys, writes settings or
/// touches the login item. It only checks for an update and installs one: by asking the open app, or by itself when F13
/// is closed, without opening it.
@MainActor
enum ClaudeMode {
    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
    private static let bundleID = Bundle.main.bundleIdentifier ?? ""

    static func app() -> MCPApp { app(updater: Updater(repository: info("F13UpdateRepository"), team: info("F13Team")), bundleID: bundleID) }

    /// Also for the tests, with a made-up GitHub and app.
    static func app(updater: Updater, bundleID: String, appIDs: [String]? = nil) -> MCPApp {
        let own = Release.build(of: updater.installed)
        let isAllowed: @MainActor @Sendable () -> Bool = { ClaudeAccess.isOn(bundleID: bundleID) }
        let updates = updates(updater, isAllowed: isAllowed, isAppOpen: { isAppOpen(appIDs ?? [Move.oldID, bundleID]) })
        let tools = F13Tools.tools(check: { await updates.check($0) }, update: { await updates.update($0) })
        return F13Tools.app(version: own?.description ?? "", tools: tools, isAllowed: isAllowed, replacedBy: {
            // An update has put another build on the disk since this program started.
            guard let now = Release.build(of: updater.installed), now != own else { return nil }
            return now.description
        })
    }

    /// The app that a person opened. This program never counts: it starts no app object, so macOS does not list it.
    private static func isAppOpen(_ identifiers: [String]) -> Bool {
        identifiers.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:)).contains { $0.processIdentifier != getpid() }
    }

    private static func updates(_ updater: Updater, isAllowed: @escaping @MainActor () -> Bool,
                                isAppOpen: @escaping @MainActor () -> Bool) -> ClaudeUpdate {
        // One per program; removed after every update.
        let folder = FileManager.default.temporaryDirectory.appending(path: "F13-update-" + UUID().uuidString)
        return ClaudeUpdate(ClaudeUpdate.World(
            isSet: updater.isSet,
            installed: { Release.build(of: updater.installed) },
            latest: { try await updater.latestRelease() },
            // Also false when macOS runs a fresh download from a read-only place.
            canReplace: { FileManager.default.isWritableFile(atPath: updater.installed.deletingLastPathComponent().path) },
            isAppOpen: isAppOpen,
            isAllowed: isAllowed,
            askApp: { DistributedNotificationCenter.default().postNotificationName(F13Tools.updateNow, object: nil, userInfo: nil, deliverImmediately: true) },
            fetch: { try await updater.download($0, to: folder) },
            verify: { try await updater.verify($0, version: $1.version, over: $2) },
            // F13 is closed, and stays closed: nothing is opened after the update.
            replace: { try updater.replace(with: $0, check: $1) },
            isInstalledSigned: { updater.isSigned(updater.installed) },
            cleanUp: { Unpack.remove(folder) }))
    }
}
