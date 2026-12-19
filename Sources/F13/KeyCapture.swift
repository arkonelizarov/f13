import AppKit

/// Reads the next key pressed while the F13 window is open. It sees nothing typed in other apps, so it needs no permission.
@MainActor
final class KeyCapture {
    private var monitor: Any?

    func start(_ onPress: @escaping @MainActor (UInt16) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if Self.isWindowShortcut(event) { return event }
            MainActor.assumeIsolated {
                if Self.isPress(event) { onPress(event.keyCode) }
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// ⌘Q and ⌘W work also while F13 waits for a key.
    nonisolated static func isWindowShortcut(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            && ["q", "w"].contains(event.characters?.lowercased())
    }

    /// Modifier keys send the same event when pressed and when let go; the flags tell which.
    private static func isPress(_ event: NSEvent) -> Bool {
        if event.type == .keyDown { return !event.isARepeat }
        let flags: [UInt16: UInt] = [54: 0x10, 55: 0x08, 56: 0x02, 58: 0x20, 59: 0x01, 60: 0x04, 61: 0x40, 62: 0x2000]
        return flags[event.keyCode].map { event.modifierFlags.rawValue & $0 != 0 } ?? true
    }

    /// Waits until the key is up. Changing a key that is held down could leave its old job stuck on.
    /// False if it is still down after five seconds.
    static func released(_ code: UInt16) async -> Bool {
        // Caps Lock reports its light rather than the key, and holding it does nothing.
        if code == 57 {
            try? await Task.sleep(for: .milliseconds(300))
            return true
        }
        for _ in 0..<250 where CGEventSource.keyState(.hidSystemState, key: code) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(50))
        return !CGEventSource.keyState(.hidSystemState, key: code)
    }
}
