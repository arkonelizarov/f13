/// One entry of macOS's key mapping: `source` acts as `target`.
public struct KeyMapping: Hashable, Sendable {
    public let source: UInt64
    public let target: UInt64

    public init(source: UInt64, target: UInt64) {
        self.source = source
        self.target = target
    }

    var key: FunctionKey? { FunctionKey(usage: target) }
}

/// What the user chose, and how it fits into mappings that may also hold entries from other tools.
/// macOS keeps a mapping only as long as its keyboard stays connected, so what is remembered per keyboard ends with it.
struct Assignments: Codable, Equatable {
    /// Keys in use on every keyboard.
    private(set) var chosen: [UInt64: FunctionKey] = [:]
    /// Keys the user took back. Remembered because another tool may turn them into F13 to F20 again at login.
    private(set) var released: Set<UInt64> = []
    /// What other tools had a chosen key do, for each keyboard. It gets that back later.
    private var earlier: [String: [UInt64: UInt64]] = [:]
    /// Other tools' entries that are set aside while the user presses a key, for each keyboard.
    var lifted: [String: [UInt64: UInt64]] = [:]

    /// Takes over keys that another tool turned into F13 to F20 on all keyboards, so that they stay.
    mutating func adopt(_ global: [KeyMapping]) {
        for mapping in global where chosen[mapping.source] == nil && !released.contains(mapping.source) {
            if let key = mapping.key, SourceKey.isOffered(mapping.source) { chosen[mapping.source] = key }
        }
    }

    mutating func choose(_ source: UInt64, as key: FunctionKey) {
        chosen[source] = key
        released.remove(source)
    }

    mutating func release(_ source: UInt64) {
        chosen[source] = nil
        released.insert(source)
    }

    /// Drops what F13 could not have saved itself, in case the settings were damaged or changed.
    /// What is left of the other tools' entries follows the same conditions as `pause` and `merge`, which save them.
    mutating func dropUnknownKeys() {
        chosen = chosen.filter { SourceKey.isOffered($0.key) }
        lifted = lifted.mapValues { $0.filter { FunctionKey(usage: $0.value) != nil || SourceKey.isOffered($0.key) } }
        earlier = earlier.mapValues {
            $0.filter { SourceKey.isOffered($0.key) && FunctionKey(usage: $0.value) == nil && $0.key != $0.value }
        }
    }

    /// Forgets keyboards that are gone.
    mutating func keep(_ keyboards: Set<String>) {
        earlier = earlier.filter { keyboards.contains($0.key) }
        lifted = lifted.filter { keyboards.contains($0.key) }
    }

    /// The mapping a keyboard should have while the user presses a key: every key F13 offers acts as itself.
    mutating func pause(_ live: [KeyMapping], on keyboard: String) -> [KeyMapping] {
        live.filter { mapping in
            guard mapping.key != nil || SourceKey.isOffered(mapping.source) else { return true }
            if chosen[mapping.source]?.usage != mapping.target { lifted[keyboard, default: [:]][mapping.source] = mapping.target }
            return false
        }
    }

    /// The mapping a keyboard should have, given the one it has. Entries from other tools stay.
    mutating func merge(into live: [KeyMapping], on keyboard: String) -> [KeyMapping] {
        var live = live
        for (source, target) in (lifted.removeValue(forKey: keyboard) ?? [:]).sorted(by: { $0.key < $1.key })
        where !live.contains(where: { $0.source == source }) {
            live.append(KeyMapping(source: source, target: target))
        }

        var before = earlier.removeValue(forKey: keyboard) ?? [:]
        var result: [KeyMapping] = []
        for mapping in live {
            if chosen[mapping.source] != nil {
                if mapping.key == nil, mapping.source != mapping.target { before[mapping.source] = mapping.target }
            } else if mapping.key == nil || !released.contains(mapping.source) {
                result.append(mapping)
            }
        }
        for (source, target) in before.sorted(by: { $0.key < $1.key }) where chosen[source] == nil {
            if !result.contains(where: { $0.source == source }) { result.append(KeyMapping(source: source, target: target)) }
            before[source] = nil
        }
        if !before.isEmpty { earlier[keyboard] = before }
        return result + chosen.sorted { $0.key < $1.key }.map { KeyMapping(source: $0.key, target: $0.value.usage) }
    }
}
