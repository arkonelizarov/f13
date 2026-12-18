import SwiftUI

@main
struct F13App: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: delegate.model)
                .onAppear {
                    delegate.model.isOpen = true
                    delegate.model.refresh()
                }
                .onDisappear {
                    delegate.model.isOpen = false
                    delegate.model.cancel()
                }
                // Clicking elsewhere takes the keyboard away from the window, so it can no longer wait for a key.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in delegate.model.cancel() }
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
            .accessibilityLabel("F13: \(model.inUse) in use")
            .onAppear { motion.move(to: target) }
            .onChange(of: target) { motion.move(to: $1) }
    }

    private var target: CGFloat {
        model.waiting != nil ? Logo.waiting : model.inUse > 0 ? Logo.happy : Logo.asleep
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) { model.start() }
    func applicationWillTerminate(_ notification: Notification) { model.cancel() }
}
