import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// A real keyboard. Uses the same macOS setting as `hidutil property --set`, but for each keyboard by itself,
/// so that other tools' entries survive. macOS forgets it at restart and when a keyboard is unplugged.
struct SystemKeyboard: Keyboard {
    private static let source = "HIDKeyboardModifierMappingSrc"
    private static let target = "HIDKeyboardModifierMappingDst"
    private static var property: CFString { "UserKeyMapping" as CFString }
    // Keeps the connection open for as long as the service is used.
    private let client: IOHIDEventSystemClient
    private let service: IOHIDServiceClient
    let id: String

    static func connected() -> [SystemKeyboard] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services
            .filter { IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 }
            .map { SystemKeyboard(client: client, service: $0, id: "\(startup)/\(IOHIDServiceClientGetRegistryID($0))") }
    }

    /// The mapping set for all keyboards at once.
    static func shared() -> [KeyMapping] {
        parse(IOHIDEventSystemClientCopyProperty(IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault), property))
    }

    static func changedInSettings() -> [UInt64] {
        let pairs = connected().flatMap { parse(IOHIDServiceClientCopyProperty($0.service, "HIDKeyboardModifierMappingPairs" as CFString)) }
        return Set(pairs.filter { $0.source != $0.target && SourceKey.isOffered($0.source) }.map(\.source)).sorted()
    }

    var mapping: [KeyMapping] { Self.parse(IOHIDServiceClientCopyProperty(service, Self.property)) }

    func write(_ mapping: [KeyMapping]) {
        let entries = mapping.map { [Self.source: NSNumber(value: $0.source), Self.target: NSNumber(value: $0.target)] }
        IOHIDServiceClientSetProperty(service, Self.property, entries as CFArray)
    }

    private static func parse(_ value: CFTypeRef?) -> [KeyMapping] {
        (value as? [[String: NSNumber]] ?? []).compactMap { entry in
            guard let source = entry[source], let target = entry[target] else { return nil }
            return KeyMapping(source: source.uint64Value, target: target.uint64Value)
        }
    }

    /// Different after every restart, because macOS may then reuse a keyboard's number.
    private static let startup: String = {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        var text = [UInt8](repeating: 0, count: size)
        sysctlbyname("kern.bootsessionuuid", &text, &size, nil, 0)
        return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self)
    }()
}

extension KeyboardSystem {
    /// The keyboards of this Mac.
    public static var mac: KeyboardSystem {
        KeyboardSystem(keyboards: { SystemKeyboard.connected() }, shared: SystemKeyboard.shared,
                       changedInSettings: SystemKeyboard.changedInSettings, turnOffCapsLock: turnOffCapsLockOfMac)
    }
}

private func turnOffCapsLockOfMac() {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
    defer { IOObjectRelease(service) }
    var connection: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else { return }
    defer { IOServiceClose(connection) }
    IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), false)
}
