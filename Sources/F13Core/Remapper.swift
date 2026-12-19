import Foundation

/// One connected keyboard and its key mapping.
public protocol Keyboard {
    /// The same for as long as the keyboard stays connected, and never used again.
    var id: String { get }
    var mapping: [KeyMapping] { get }
    func write(_ mapping: [KeyMapping])
}

/// What F13 needs from macOS. Tests use made-up keyboards instead.
public struct KeyboardSystem {
    public var keyboards: () -> [any Keyboard]
    /// The mapping set for all keyboards at once, as `hidutil property --set` does.
    public var shared: () -> [KeyMapping]
    /// Keys changed in System Settings → Modifier Keys.
    public var changedInSettings: () -> [UInt64]
    public var turnOffCapsLock: () -> Void

    public init(keyboards: @escaping () -> [any Keyboard], shared: @escaping () -> [KeyMapping] = { [] },
                changedInSettings: @escaping () -> [UInt64] = { [] }, turnOffCapsLock: @escaping () -> Void = {}) {
        self.keyboards = keyboards
        self.shared = shared
        self.changedInSettings = changedInSettings
        self.turnOffCapsLock = turnOffCapsLock
    }
}

/// Keeps every connected keyboard in step with what the user chose, and remembers it.
@MainActor
public final class Remapper {
    /// The keys that act as each function key, whoever set them.
    public private(set) var inUse: [FunctionKey: [UInt64]] = [:]
    /// The saved keys could not be read, or not all of them. What was saved stays under another name.
    public let foundDamage: Bool
    /// Why macOS refused the last change: another app had changed a letter, a digit or a number pad sign on that keyboard.
    /// macOS ignores a whole mapping that holds one of those, so trying again does not help.
    public private(set) var isBlockedByOtherApp = false
    private var assignments: Assignments
    private var isPaused = false
    private let system: KeyboardSystem
    private let defaults: UserDefaults

    public init(defaults: UserDefaults, system: KeyboardSystem) {
        self.defaults = defaults
        self.system = system
        let saved = defaults.object(forKey: "assignments")
        let read = (saved as? Data).flatMap { try? JSONDecoder().decode(Assignments.self, from: $0) }
        assignments = read ?? Assignments()
        assignments.dropUnknownKeys()
        foundDamage = saved != nil && read?.chosen != assignments.chosen
        if foundDamage {
            // Nothing that was put aside earlier is overwritten.
            var number = 1
            while defaults.object(forKey: "damagedAssignments\(number)") != nil { number += 1 }
            defaults.set(saved, forKey: "damagedAssignments\(number)")
        }
    }

    /// Puts the keys in place wherever they are missing. False if macOS refused.
    @discardableResult
    public func apply() -> Bool {
        var next = assignments
        if !isPaused { next.adopt(system.shared()) }
        return write(next)
    }

    /// `source` becomes `key`. A key that had this place before goes back to normal.
    public func assign(_ source: UInt64, to key: FunctionKey) -> Bool {
        var next = assignments
        for other in inUse[key] ?? [] where other != source { next.release(other) }
        next.choose(source, as: key)
        return finish(next)
    }

    /// Every key that acts as `key` gets its normal job back.
    public func release(_ key: FunctionKey) -> Bool {
        var next = assignments
        for source in inUse[key] ?? [] { next.release(source) }
        return finish(next)
    }

    /// Lets every key act as itself for a moment, so the user can press it. Saved first, so a crash loses nothing.
    public func pause() {
        apply()
        isPaused = true
        write(assignments)
    }

    @discardableResult
    public func resume() -> Bool { finish(assignments) }

    /// If macOS refuses, everything stays as it was, so the window never shows a key that does not work.
    private func finish(_ next: Assignments) -> Bool {
        isPaused = false
        let old = assignments
        if write(next) { return true }
        let wasBlocked = isBlockedByOtherApp
        write(old)
        isBlockedByOtherApp = wasBlocked
        return false
    }

    /// Writes only where something differs, and reads it back: macOS can ignore a mapping without saying so.
    /// False if every keyboard that needed a change refused it. Some Macs have a built-in device that counts as a
    /// keyboard but never takes a mapping; it does not matter while another keyboard has the keys.
    @discardableResult
    private func write(_ wanted: Assignments) -> Bool {
        let keyboards = system.keyboards()
        var next = wanted
        if !keyboards.isEmpty { next.keep(Set(keyboards.map(\.id))) }
        let plans = keyboards.map { keyboard in
            let live = keyboard.mapping
            let mapping = isPaused ? next.pause(live, on: keyboard.id) : next.merge(into: live, on: keyboard.id)
            return (keyboard: keyboard, live: live, mapping: mapping)
        }
        // Until the writing is done, a crash must not lose what was set aside.
        var safe = next
        safe.lifted.merge(wanted.lifted) { new, _ in new }
        save(safe)

        var tried = 0, refused = 0, refusedWithKeys = 0
        isBlockedByOtherApp = false
        for plan in plans where Set(plan.mapping) != Set(plan.live) {
            tried += 1
            plan.keyboard.write(plan.mapping)
            if Set(plan.keyboard.mapping) != Set(plan.mapping) {
                refused += 1
                if plan.mapping.contains(where: { SourceKey.isTyping($0.source) }) { isBlockedByOtherApp = true }
                if !plan.live.isEmpty { refusedWithKeys += 1 }
            } else if plan.mapping.contains(where: { $0.source == SourceKey.capsLock }) {
                // Otherwise it could stay on with no key left to turn it off.
                system.turnOffCapsLock()
            }
        }
        assignments = next
        save(next)
        inUse = currentKeys(keyboards)
        let isInPlace = plans.contains { !$0.mapping.isEmpty && Set($0.live) == Set($0.mapping) }
        return refused < tried || refusedWithKeys == 0 && (tried == 0 || isInPlace)
    }

    private func currentKeys(_ keyboards: [any Keyboard]) -> [FunctionKey: [UInt64]] {
        var all = Set(assignments.chosen.map { KeyMapping(source: $0.key, target: $0.value.usage) })
        for keyboard in keyboards {
            let aside = (assignments.lifted[keyboard.id] ?? [:]).map { KeyMapping(source: $0.key, target: $0.value) }
            all.formUnion((keyboard.mapping + aside).filter { assignments.chosen[$0.source] == nil && !assignments.released.contains($0.source) })
        }
        var result: [FunctionKey: [UInt64]] = [:]
        for mapping in all.sorted(by: { $0.source < $1.source }) {
            if let key = mapping.key { result[key, default: []].append(mapping.source) }
        }
        return result
    }

    private func save(_ assignments: Assignments) {
        // Nothing is written in its place: the keys saved before are better than none.
        guard let data = try? JSONEncoder().encode(assignments) else { return NSLog("F13 could not save its keys.") }
        if data != defaults.data(forKey: "assignments") { defaults.set(data, forKey: "assignments") }
    }
}
