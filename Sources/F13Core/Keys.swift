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

    /// The key behind a macOS key code, or nil if it is needed for typing.
    public init?(keyCode: UInt16) {
        guard let entry = Self.table.first(where: { $0.code == keyCode }) else { return nil }
        usage = 0x7_0000_0000 + entry.usage
        name = entry.name
    }

    public static func name(of usage: UInt64) -> String {
        table.first { 0x7_0000_0000 + $0.usage == usage }?.name ?? "Key " + String(usage & 0xFFFF, radix: 16, uppercase: true)
    }

    private static let table: [(code: UInt16, usage: UInt64, name: String)] = [
        (57, 0x39, "Caps Lock"),
        (54, 0xE7, "Right ⌘"), (61, 0xE6, "Right ⌥"), (60, 0xE5, "Right ⇧"), (62, 0xE4, "Right ⌃"),
        (110, 0x65, "Menu"), (114, 0x49, "Insert"), (117, 0x4C, "Del ⌦"),
        (115, 0x4A, "Home"), (119, 0x4D, "End"), (116, 0x4B, "Page Up"), (121, 0x4E, "Page Down"),
        (71, 0x53, "Num Lock"), (75, 0x54, "Num /"), (67, 0x55, "Num *"), (78, 0x56, "Num −"), (69, 0x57, "Num +"),
        (76, 0x58, "Num Enter"), (81, 0x67, "Num ="), (65, 0x63, "Num ."),
        (82, 0x62, "Num 0"), (83, 0x59, "Num 1"), (84, 0x5A, "Num 2"), (85, 0x5B, "Num 3"), (86, 0x5C, "Num 4"),
        (87, 0x5D, "Num 5"), (88, 0x5E, "Num 6"), (89, 0x5F, "Num 7"), (91, 0x60, "Num 8"), (92, 0x61, "Num 9"),
    ]
}
