import Foundation
import IOKit
import IOKit.hid

/// Says when a keyboard is connected. macOS gives a new keyboard an empty mapping.
@MainActor
final class KeyboardWatcher {
    private let onConnect: () -> Void
    private var iterator: io_iterator_t = 0

    init(onConnect: @escaping () -> Void) {
        self.onConnect = onConnect
        guard let port = IONotificationPortCreate(kIOMainPortDefault),
              let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary? else { return }
        matching[kIOHIDDeviceUsagePageKey] = kHIDPage_GenericDesktop
        matching[kIOHIDDeviceUsageKey] = kHIDUsage_GD_Keyboard
        IONotificationPortSetDispatchQueue(port, .main)
        // The watcher lives as long as the app.
        let context = Unmanaged.passRetained(self).toOpaque()
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matching, { context, iterator in
            let watcher = Unmanaged<KeyboardWatcher>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated {
                watcher.drain(iterator)
                watcher.onConnect()
            }
        }, context, &iterator)
        drain(iterator)
    }

    /// The next notification only comes after the last ones were read.
    private func drain(_ iterator: io_iterator_t) {
        while case let device = IOIteratorNext(iterator), device != 0 { IOObjectRelease(device) }
    }
}
