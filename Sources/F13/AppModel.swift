import AppKit
import F13Core

@MainActor
final class AppModel: ObservableObject {
    /// The keys that act as each function key.
    @Published private(set) var inUse: [FunctionKey: [UInt64]] = [:]
    /// The function key that waits for a key press.
    @Published private(set) var waiting: FunctionKey?
    @Published var message: String?
    /// Open F13 at login. Without it, macOS forgets the keys at restart.
    @Published var autoLaunch = true
    /// Install new versions by itself. Turning it on checks at once.
    @Published var autoUpdate: Bool {
        didSet {
            defaults.set(autoUpdate, forKey: "autoUpdate")
            lastUsed = .now
            if autoUpdate, !oldValue { Task { await updater.check() } }
        }
    }
    /// What the updater is doing right now, if anything.
    @Published var updateNote: String?
    /// Lets Claude check for an update and install it. Off until the person turns it on here.
    @Published private(set) var claudeAccess = false
    /// The window says that Claude has to be connected, until the help is opened or access is turned off.
    @Published private(set) var showsConnectHint = false
    private var askedForUpdate: NSObjectProtocol?

    static let refused = "macOS refused the change. Please try again."
    static let blocked = "Another app changed letter or digit keys. Undo that first."
    static let allowLogin = "Allow F13 in System Settings → General → Login Items."
    /// After moving from a version that did not say whether Auto-launch was on.
    static let askLogin = "Turn on Auto-launch to keep your keys after a restart."
    static let loginRefused = "Could not change Auto-launch."
    static let move = "Move F13 to Applications."
    static let damaged = "Saved keys were damaged. Please choose them again."
    private let defaults: UserDefaults
    private let system: KeyboardSystem
    private let loginItem: LoginItem
    /// True in the disk image, and where macOS runs an app that was opened in Downloads. F13 will not stay there.
    private let isOnReadOnlyDisk: Bool
    private let remapper: Remapper
    private let updater: Updater
    private let capture = KeyCapture()
    private var watcher: KeyboardWatcher?
    private var taking: Task<Void, Never>?
    @Published private(set) var isOpen = false
    /// Closes the window, for Escape.
    var closeWindow: () -> Void = {}
    /// What VoiceOver was told, as long as it is true.
    private var told: [String] = []
    private var lastUsed = ContinuousClock.now
    /// An update waits until the window is closed or was left alone for five minutes, and never cuts off a choice.
    var isUnused: Bool { isUnused(at: .now) }
    func isUnused(at now: ContinuousClock.Instant) -> Bool { waiting == nil && (!isOpen || now - lastUsed > .seconds(300)) }

    init(defaults: UserDefaults = .standard, system: KeyboardSystem = .mac, loginItem: LoginItem = .mac,
         isOnReadOnlyDisk: Bool = AppModel.isOnReadOnlyDisk(Bundle.main.bundleURL)) {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        self.defaults = defaults
        self.system = system
        self.loginItem = loginItem
        self.isOnReadOnlyDisk = isOnReadOnlyDisk
        remapper = Remapper(defaults: defaults, system: system)
        autoUpdate = defaults.object(forKey: "autoUpdate") as? Bool ?? true
        updater = Updater(repository: info("F13UpdateRepository"), team: info("F13Team"))
        readClaudeAccess()
    }

    private var hint: ConnectHint { ConnectHint(defaults) }

    /// Anything but a clear yes is off.
    private var isClaudeAllowed: Bool { ClaudeAccess.isOn(defaults.object(forKey: ClaudeAccess.key)) }

    private func readClaudeAccess() {
        claudeAccess = isClaudeAllowed
        showsConnectHint = hint.isShown(accessOn: claudeAccess)
    }

    func setClaudeAccess(_ isOn: Bool) {
        lastUsed = .now
        defaults.set(isOn, forKey: ClaudeAccess.key)
        hint.accessChanged()
        readClaudeAccess()
    }

    /// "Show How": the steps to connect Claude, on superdone.co.
    func openClaudeHelp() {
        lastUsed = .now
        hint.helpShown()
        readClaudeAccess()
        NSWorkspace.shared.open(ConnectHint.help)
    }

    /// Not whether the folder can be written to: without an administrator's rights, Applications cannot either.
    nonisolated static func isOnReadOnlyDisk(_ app: URL) -> Bool {
        (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
    }

    /// Called once by the running app; tests and screenshots do without it.
    func start() {
        // Where F13 does not stay, this does not count as the first start.
        if !defaults.bool(forKey: "started"), !isOnReadOnlyDisk {
            defaults.set(true, forKey: "started")
            setAutoLaunch(true)
        }
        autoLaunch = loginItem.status() == .enabled
        if defaults.bool(forKey: "askAutoLaunch") {
            // Kept until the window has shown it: F13 may start again before that.
            if autoLaunch { defaults.removeObject(forKey: "askAutoLaunch") } else { message = Self.askLogin }
        }
        if remapper.foundDamage { message = Self.damaged }
        refresh()
        watcher = KeyboardWatcher { [weak self] in self?.refresh(after: [1, 4]) }
        // Another tool may set its own keys at login, a little after F13.
        refresh(after: [3, 15, 60])
        Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                self?.refresh(after: [1, 5])
            }
        }
        updater.onNote = { [weak self] in self?.updateNote = $0 }
        // Claude asked the program it started for an update. Followed even with Auto-update off, while access is on.
        askedForUpdate = DistributedNotificationCenter.default().addObserver(forName: F13Tools.updateNow, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isClaudeAllowed else { return }
                await self.updater.check(asked: { [weak self] in self?.isClaudeAllowed ?? false })
            }
        }
        updater.start(isEnabled: { [weak self] in self?.autoUpdate ?? false }, canRestart: { [weak self] in self?.isUnused ?? false })
    }

    func opened() {
        guard !isOpen else { return }
        isOpen = true
        lastUsed = .now
        autoLaunch = loginItem.status() == .enabled
        readClaudeAccess()
        refresh()
        if message == Self.askLogin { defaults.removeObject(forKey: "askAutoLaunch") }
        // Anything else is more important.
        if message == nil, isOnReadOnlyDisk { message = Self.move }
    }

    func closed() {
        isOpen = false
        cancel()
        // Read by now. The next click on the icon says it again if it is still true.
        if loginMessage || message == Self.damaged || message == Self.move { message = nil }
    }

    /// What VoiceOver should say now without being asked: a new message, or that F13 waits for a key. Everything only once.
    func news() -> String? {
        let current = [waiting.map(Self.prompt), message].compactMap { $0 }
        let new = isOpen ? current.filter { !told.contains($0) } : []
        told = isOpen ? current : told.filter(current.contains)
        return new.isEmpty ? nil : new.joined(separator: ". ")
    }

    static func prompt(_ key: FunctionKey) -> String { "Press a key for \(key.name)" }

    /// Puts the keys in place wherever they are missing.
    func refresh() {
        report(remapper.apply())
    }

    private func refresh(after seconds: [Double]) {
        for delay in seconds {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                self?.refresh()
            }
        }
    }

    /// Waits for a key press that becomes `key`. A second click cancels.
    func choose(_ key: FunctionKey) {
        lastUsed = .now
        guard waiting != key else { return cancel() }
        taking?.cancel()
        taking = nil
        waiting = key
        message = system.changedInSettings().first.map { "First reset \(SourceKey.name(of: $0)) in Settings → Modifier Keys." }
        remapper.pause()
        inUse = remapper.inUse
        capture.start { [weak self] in self?.pressed($0) }
    }

    func cancel() {
        guard waiting != nil else { return }
        lastUsed = .now
        taking?.cancel()
        stopWaiting()
        report(remapper.resume())
    }

    func release(_ key: FunctionKey) {
        lastUsed = .now
        cancel()
        report(remapper.release(key))
    }

    func pressed(_ code: UInt16) {
        guard let key = waiting, taking == nil else { return }
        if code == 53 { return cancel() }   // Esc
        guard let source = SourceKey(keyCode: code) else {
            message = "You need that key. Try Caps Lock, right ⌘ or right ⌥."
            return
        }
        taking = Task {
            let isUp = await KeyCapture.released(code)
            guard !Task.isCancelled else { return }
            guard isUp else { return cancel() }
            lastUsed = .now
            stopWaiting()
            report(remapper.assign(source.usage, to: key))
        }
    }

    private func stopWaiting() {
        capture.stop()
        taking = nil
        waiting = nil
        message = nil
    }

    private func report(_ succeeded: Bool) {
        if inUse != remapper.inUse { inUse = remapper.inUse }
        if !succeeded {
            message = remapper.isBlockedByOtherApp ? Self.blocked : Self.refused
        } else if message == Self.refused || message == Self.blocked {
            message = nil
        }
    }

    /// The icon shows what macOS says, because the user can also change it in System Settings.
    func setAutoLaunch(_ isOn: Bool) {
        lastUsed = .now
        if loginMessage { message = nil }
        defaults.removeObject(forKey: "askAutoLaunch")
        // Decided by the person, so the first start from Applications does not turn it on again.
        if !isOn { defaults.set(true, forKey: "started") }
        do {
            // Also before turning it on: a login item that is there already may lead to a disk image that was ejected.
            if !isOn || loginItem.status() == .enabled { try loginItem.unregister() }
            if isOn { try loginItem.register() }
        } catch {
            NSLog("F13 login item: %@", error.localizedDescription)
        }
        let status = loginItem.status()
        autoLaunch = status == .enabled
        guard autoLaunch != isOn else { return }
        // Once turned off in System Settings, it can only be allowed again there.
        message = isOn && status == .requiresApproval ? Self.allowLogin : Self.loginRefused
    }

    private var loginMessage: Bool { [Self.allowLogin, Self.askLogin, Self.loginRefused].contains(message) }
}
