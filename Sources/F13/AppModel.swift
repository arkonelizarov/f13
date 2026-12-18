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
    /// Remembered, because the renamed F13 cannot ask macOS about this one's login item.
    @Published var autoLaunch = true {
        didSet { defaults.set(autoLaunch, forKey: "autoLaunch") }
    }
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

    private static let refused = "macOS refused the change. Please try again."
    static let allowLogin = "Allow F13 in System Settings → General → Login Items."
    static let loginRefused = "Could not change Auto-launch."
    private let defaults: UserDefaults
    private let system: KeyboardSystem
    private let loginItem: LoginItem
    private let remapper: Remapper
    private let updater: Updater
    private let capture = KeyCapture()
    private var watcher: KeyboardWatcher?
    private var taking: Task<Void, Never>?
    @Published private(set) var isOpen = false
    /// Closes the window, for Escape.
    var closeWindow: () -> Void = {}
    private var lastUsed = ContinuousClock.now
    /// An update waits until the window is closed or was left alone for five minutes, and never cuts off a choice.
    var isUnused: Bool { isUnused(at: .now) }
    func isUnused(at now: ContinuousClock.Instant) -> Bool { waiting == nil && (!isOpen || now - lastUsed > .seconds(300)) }

    init(defaults: UserDefaults = .standard, system: KeyboardSystem = .mac, loginItem: LoginItem = .mac) {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        self.defaults = defaults
        self.system = system
        self.loginItem = loginItem
        remapper = Remapper(defaults: defaults, system: system)
        autoUpdate = defaults.object(forKey: "autoUpdate") as? Bool ?? true
        updater = Updater(repository: info("F13UpdateRepository"), team: info("F13Team"))
    }

    /// Called once by the running app; tests and screenshots do without it.
    func start() {
        if !defaults.bool(forKey: "started") {
            defaults.set(true, forKey: "started")
            setAutoLaunch(true)
        }
        // An update to the renamed F13 was cut off after the login item was removed.
        if defaults.bool(forKey: "leftLogin") { takeLoginBack() }
        autoLaunch = loginItem.status() == .enabled
        refresh()
        watcher = KeyboardWatcher { [weak self] in self?.refresh(after: [1, 4]) }
        // Another tool may set its own keys at login, a little after F13.
        refresh(after: [3, 15, 60])
        Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                self?.refresh(after: [1, 5])
            }
        }
        updater.onRename = { [weak self] in self?.leaveLogin() }
        updater.onRenameFailed = { [weak self] in self?.takeLoginBack() }
        updater.onNote = { [weak self] in self?.updateNote = $0 }
        updater.start(isEnabled: { [weak self] in self?.autoUpdate ?? false }, canRestart: { [weak self] in self?.isUnused ?? false })
    }

    func opened() {
        guard !isOpen else { return }
        isOpen = true
        lastUsed = .now
        autoLaunch = loginItem.status() == .enabled
        refresh()
    }

    func closed() {
        isOpen = false
        cancel()
        // Read by now. The next click on the icon says it again if it is still true.
        if loginMessage { message = nil }
    }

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
            message = Self.refused
        } else if message == Self.refused {
            message = nil
        }
    }

    /// The icon shows what macOS says, because the user can also change it in System Settings.
    func setAutoLaunch(_ isOn: Bool) {
        lastUsed = .now
        if loginMessage { message = nil }
        do {
            if isOn { try loginItem.register() } else { try loginItem.unregister() }
        } catch {
            NSLog("F13 login item: %@", error.localizedDescription)
        }
        let status = loginItem.status()
        autoLaunch = status == .enabled
        guard autoLaunch != isOn else { return }
        // Once turned off in System Settings, it can only be allowed again there.
        message = isOn && status == .requiresApproval ? Self.allowLogin : Self.loginRefused
    }

    /// The renamed F13 is another app to macOS and cannot remove this one's login item, so this one does it first.
    func leaveLogin() {
        let status = loginItem.status()
        autoLaunch = status == .enabled
        guard status == .enabled || status == .requiresApproval else { return }
        defaults.set(status == .enabled, forKey: "leftLogin")
        do { try loginItem.unregister() } catch {
            // The old entry then opens the renamed F13, which is in the same place.
            NSLog("F13 login item: %@", error.localizedDescription)
        }
    }

    /// The renamed F13 was not installed after all.
    func takeLoginBack() {
        if defaults.bool(forKey: "leftLogin"), loginItem.status() != .enabled { setAutoLaunch(true) }
        defaults.removeObject(forKey: "leftLogin")
    }

    private var loginMessage: Bool { message == Self.allowLogin || message == Self.loginRefused }
}
