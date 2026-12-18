/// One entry of macOS's key mapping: `source` acts as `target`.
public struct KeyMapping: Hashable, Sendable {
    public let source: UInt64
    public let target: UInt64

    public init(source: UInt64, target: UInt64) {
        self.source = source
        self.target = target
    }
}

/// What the user chose, and how it fits into a mapping that may also hold entries from other tools.
public struct Assignments: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var key: FunctionKey
        /// What another tool had this key do before. It gets that back later.
        var previous: UInt64?
    }

    /// Keys in use, by what the keyboard sends.
    private(set) var used: [UInt64: Entry] = [:]
    /// Keys the user took back, with their earlier job. Remembered because another tool may map them again at login.
    private(set) var released: [UInt64: UInt64?] = [:]

    public init() {}

    public func sources(of key: FunctionKey) -> [UInt64] {
        used.filter { $0.value.key == key }.keys.sorted()
    }

    /// Takes over keys that another tool already turned into F13 to F20, so the window shows them and they stay.
    public mutating func adopt(_ live: [KeyMapping]) {
        for mapping in live where used[mapping.source] == nil && released[mapping.source] == nil {
            if let key = FunctionKey(usage: mapping.target) { used[mapping.source] = Entry(key: key) }
        }
    }

    /// `source` becomes `key`. A key that had this place before goes back to normal.
    public mutating func assign(_ source: UInt64, to key: FunctionKey, live: [KeyMapping]) {
        for other in sources(of: key) where other != source { release(other) }
        let mapped = live.first { $0.source == source }?.target
        let foreign = mapped.flatMap { FunctionKey(usage: $0) == nil && $0 != source ? $0 : nil }
        used[source] = Entry(key: key, previous: foreign ?? used[source]?.previous ?? released[source] ?? nil)
        released[source] = nil
    }

    /// Every key that acts as `key` gets its normal job back.
    public mutating func release(_ key: FunctionKey) {
        sources(of: key).forEach { release($0) }
    }

    private mutating func release(_ source: UInt64) {
        guard let entry = used.removeValue(forKey: source) else { return }
        released.updateValue(entry.previous, forKey: source)
    }

    /// The mapping a keyboard should have, given the one it has. Entries from other tools stay.
    /// While `paused`, the keys in use act as themselves, so the user can press one to move it.
    public func merged(into live: [KeyMapping], paused: Bool = false) -> [KeyMapping] {
        var result: [KeyMapping] = []
        for mapping in live {
            if used[mapping.source] != nil { continue }
            if let previous = released[mapping.source], FunctionKey(usage: mapping.target) != nil {
                if let previous { result.append(KeyMapping(source: mapping.source, target: previous)) }
                continue
            }
            result.append(mapping)
        }
        if !paused {
            result += used.sorted { $0.key < $1.key }.map { KeyMapping(source: $0.key, target: $0.value.key.usage) }
        }
        return result
    }
}
