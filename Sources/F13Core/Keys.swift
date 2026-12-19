/// One of the extra function keys. macOS has no key codes after F20, so apps never see F21 to F24.
public enum FunctionKey: Int, CaseIterable, Codable, Sendable, Identifiable {
    case f13 = 13, f14, f15, f16, f17, f18, f19, f20

    public var id: Int { rawValue }
    public var name: String { "F\(rawValue)" }
    /// The key as keyboards send it: the USB keyboard page, then F13 = 0x68 and up.
    public var usage: UInt64 { 0x7_0000_0068 + UInt64(rawValue - 13) }

    public init?(usage: UInt64) {
        guard let key = Self.allCases.first(where: { $0.usage == usage }) else { return nil }
        self = key
    }
}

/// A key on the keyboard that can be given away.
public struct SourceKey: Hashable, Sendable {
    public let usage: UInt64
    public let name: String

    public static let capsLock: UInt64 = 0x7_0000_0039

    /// True for the keys F13 offers.
    public static func isOffered(_ usage: UInt64) -> Bool { table.contains { 0x7_0000_0000 + $0.usage == usage } }

    /// The key behind a macOS key code, or nil if it is needed for typing.
    public init?(keyCode: UInt16) {
        guard let entry = Self.table.first(where: { $0.code == keyCode }) else { return nil }
        usage = 0x7_0000_0000 + entry.usage
        name = entry.name
    }

    public static func name(of usage: UInt64) -> String {
        table.first { 0x7_0000_0000 + $0.usage == usage }?.name ?? "Key " + String(usage & 0xFFFF, radix: 16, uppercase: true)
    }

    /// True for letters, digits and number pad signs.
    static func isTyping(_ usage: UInt64) -> Bool {
        [0x04...0x27, 0x54...0x57, 0x59...0x63, 0x67...0x67, 0x85...0x86].contains { $0.contains(usage &- 0x7_0000_0000) }
    }

    /// No letters, digits or number pad signs: macOS ignores a keyboard's whole mapping if it holds one of those.
    private static let table: [(code: UInt16, usage: UInt64, name: String)] = [
        (57, 0x39, "Caps Lock"),
        (54, 0xE7, "Right ⌘"), (61, 0xE6, "Right ⌥"), (60, 0xE5, "Right ⇧"), (62, 0xE4, "Right ⌃"),
        (110, 0x65, "Menu"), (114, 0x49, "Insert"), (117, 0x4C, "Del ⌦"),
        (115, 0x4A, "Home"), (119, 0x4D, "End"), (116, 0x4B, "Page Up"), (121, 0x4E, "Page Down"),
        (71, 0x53, "Num Lock"), (76, 0x58, "Num Enter"),
    ]
}
