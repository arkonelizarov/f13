import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// A real keyboard. Uses the same macOS setting as `hidutil property --set`, but for each keyboard by itself,
/// so that other tools' entries survive. macOS forgets it at restart and when a keyboard is unplugged.
public struct SystemKeyboard: Keyboard {
    private static var property: CFString { "UserKeyMapping" as CFString }
    private static let source = "HIDKeyboardModifierMappingSrc"
    private static let target = "HIDKeyboardModifierMappingDst"
    // Keeps the connection open for as long as the service is used.
    private let client: IOHIDEventSystemClient
    private let service: IOHIDServiceClient

    public static func connected() -> [SystemKeyboard] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services
            .filter { IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 }
            .map { SystemKeyboard(client: client, service: $0) }
    }

    public var mapping: [KeyMapping] {
        let entries = IOHIDServiceClientCopyProperty(service, Self.property) as? [[String: NSNumber]] ?? []
        return entries.compactMap { entry in
            guard let source = entry[Self.source], let target = entry[Self.target] else { return nil }
            return KeyMapping(source: source.uint64Value, target: target.uint64Value)
        }
    }

    public func write(_ mapping: [KeyMapping]) -> Bool {
        let entries = mapping.map { [Self.source: NSNumber(value: $0.source), Self.target: NSNumber(value: $0.target)] }
        return IOHIDServiceClientSetProperty(service, Self.property, entries as CFArray)
    }
}

/// Switches Caps Lock itself off. Otherwise it could stay on with no key left to turn it off.
public func turnOffCapsLock() {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
    defer { IOObjectRelease(service) }
    var connection: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else { return }
    defer { IOServiceClose(connection) }
    IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), false)
}
