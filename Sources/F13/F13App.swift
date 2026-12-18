import SwiftUI

@main
struct F13App: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: delegate.model)
                .onAppear { delegate.model.opened() }
                .onDisappear { delegate.model.closed() }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in delegate.model.opened() }
                // Clicking elsewhere takes the keyboard away from the window, so it can no longer wait for a key.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in delegate.model.closed() }
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @StateObject private var motion = LogoMotion()

    var body: some View {
        Image(nsImage: Logo.menuBarImage(motion.position))
            .accessibilityLabel("F13: \(model.inUse.count) in use")
            .onAppear { motion.move(to: target) }
            .onChange(of: target) { motion.move(to: $1) }
    }

    private var target: CGFloat {
        model.waiting != nil ? Logo.waiting : !model.inUse.isEmpty ? Logo.full : Logo.empty
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isQuiet = startedQuietly
        model.closeWindow = { [weak self] in self?.toggleWindow() }
        model.start()
        // The menu bar places the icon a moment after launch, and the window hangs under it.
        if !isQuiet { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.openWindow() } }
    }

    /// Opened again from Finder or Spotlight.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { model.cancel() }

    /// Started by macOS at login or by an update, not by a person: no window then.
    private var startedQuietly: Bool {
        if CommandLine.arguments.contains(Updater.quietly) { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    private func openWindow() {
        if !model.isOpen { toggleWindow() }
    }

    /// SwiftUI has no call that opens or closes the window of a menu bar icon, so this clicks the icon.
    private func toggleWindow() {
        func button(in view: NSView?) -> NSStatusBarButton? {
            view as? NSStatusBarButton ?? view?.subviews.lazy.compactMap { button(in: $0) }.first
        }
        NSApp.windows.lazy.compactMap { button(in: $0.contentView) }.first?.performClick(nil)
    }
}
