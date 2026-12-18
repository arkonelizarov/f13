import Foundation

/// One connected keyboard and its key mapping.
public protocol Keyboard {
    var mapping: [KeyMapping] { get }
    func write(_ mapping: [KeyMapping]) -> Bool
}

/// Keeps every connected keyboard in step with what the user chose, and remembers it.
@MainActor
public final class Remapper {
    public private(set) var assignments: Assignments
    public private(set) var isPaused = false
    private let keyboards: () -> [any Keyboard]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults, keyboards: @escaping () -> [any Keyboard]) {
        self.defaults = defaults
        self.keyboards = keyboards
        assignments = defaults.data(forKey: "assignments").flatMap { try? JSONDecoder().decode(Assignments.self, from: $0) } ?? Assignments()
    }

    /// Writes only where something differs. False if macOS refused a change.
    @discardableResult
    public func apply() -> Bool {
        let keyboards = keyboards()
        if !isPaused {
            let before = assignments
            keyboards.forEach { assignments.adopt($0.mapping) }
            if assignments != before { save() }
        }
        return write(to: keyboards)
    }

    @discardableResult
    public func assign(_ source: UInt64, to key: FunctionKey) -> Bool {
        let keyboards = keyboards()
        assignments.assign(source, to: key, live: keyboards.flatMap(\.mapping))
        return finish(keyboards)
    }

    @discardableResult
    public func release(_ key: FunctionKey) -> Bool {
        assignments.release(key)
        return finish(keyboards())
    }

    /// Lets the keys in use act as themselves for a moment. They are saved first, so a crash cannot lose them.
    public func pause() {
        apply()
        isPaused = true
        write(to: keyboards())
    }

    @discardableResult
    public func resume() -> Bool { finish(keyboards()) }

    private func finish(_ keyboards: [any Keyboard]) -> Bool {
        isPaused = false
        save()
        return write(to: keyboards)
    }

    @discardableResult
    private func write(to keyboards: [any Keyboard]) -> Bool {
        var succeeded = true
        for keyboard in keyboards {
            let live = keyboard.mapping
            let wanted = assignments.merged(into: live, paused: isPaused)
            if Set(wanted) != Set(live), !keyboard.write(wanted) { succeeded = false }
        }
        return succeeded
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(assignments), forKey: "assignments")
    }
}
