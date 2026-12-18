import AppKit
import F13Core
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var assignments: Assignments
    /// The function key that waits for a key press.
    @Published private(set) var waiting: FunctionKey?
    @Published private(set) var message: String?
    /// Open F13 at login. Without it, macOS forgets the keys at restart.
    @Published var autoLaunch: Bool {
        didSet {
            defaults.set(autoLaunch, forKey: "autoLaunch")
            updateLoginItem()
        }
    }
    /// Install new versions by itself. Turning it on checks at once.
    @Published var autoUpdate: Bool {
        didSet {
            defaults.set(autoUpdate, forKey: "autoUpdate")
            if autoUpdate, !oldValue { Task { await updater.check() } }
        }
    }
    /// What the updater is doing right now, if anything.
    @Published private(set) var updateNote: String?
    /// While the window is open, an update waits.
    var isOpen = false

    private let defaults: UserDefaults
    private let remapper: Remapper
    private let updater: Updater
    private let capture = KeyCapture()
    private var watcher: KeyboardWatcher?
    private var taking: Task<Void, Never>?

    var inUse: Int { FunctionKey.allCases.filter { !assignments.sources(of: $0).isEmpty }.count }

    init(defaults: UserDefaults = .standard, keyboards: @escaping () -> [any Keyboard] = { SystemKeyboard.connected() }) {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        self.defaults = defaults
        remapper = Remapper(defaults: defaults, keyboards: keyboards)
        assignments = remapper.assignments
        autoLaunch = defaults.object(forKey: "autoLaunch") as? Bool ?? true
        autoUpdate = defaults.object(forKey: "autoUpdate") as? Bool ?? true
        updater = Updater(repository: info("F13UpdateRepository"), team: info("F13Team"))
    }

    /// Called once by the running app; drawing the window for a screenshot does without it.
    func start() {
        updateLoginItem()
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
        updater.start(isEnabled: { [weak self] in self?.autoUpdate ?? false }, canRestart: { [weak self] in self?.isOpen == false })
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
        guard waiting != key else { return cancel() }
        taking?.cancel()
        taking = nil
        message = nil
        waiting = key
        remapper.pause()
        assignments = remapper.assignments
        capture.start { [weak self] in self?.pressed($0) }
    }

    func cancel() {
        guard waiting != nil else { return }
        taking?.cancel()
        stopWaiting()
        message = nil
        report(remapper.resume())
    }

    func release(_ key: FunctionKey) {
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
            await KeyCapture.released(code)
            guard !Task.isCancelled else { return }
            stopWaiting()
            message = nil
            report(remapper.assign(source.usage, to: key))
            if source.usage == SourceKey.capsLock { turnOffCapsLock() }
        }
    }

    private func stopWaiting() {
        capture.stop()
        taking = nil
        waiting = nil
    }

    private static let refused = "macOS refused the change. Please try again."

    private func report(_ succeeded: Bool) {
        if assignments != remapper.assignments { assignments = remapper.assignments }
        if !succeeded {
            message = Self.refused
        } else if message == Self.refused {
            message = nil
        }
    }

    private func updateLoginItem() {
        do {
            if autoLaunch {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("F13 login item: %@", error.localizedDescription)
        }
    }
}
