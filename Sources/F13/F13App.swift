import Combine
import F13Core
import SwiftUI

/// The menu bar icon and the window under it. SwiftUI's own `MenuBarExtra` cannot be opened by the app itself.
@main
@MainActor
final class F13App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let shared = F13App()
    private let model = AppModel()
    private let motion = LogoMotion()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var panel = Panel(model: model)
    private var watching: Set<AnyCancellable> = []
    private var lastClosed = ContinuousClock.now - .seconds(1)

    static func main() {
        quitOldCopy()
        Move.settings(to: .standard)
        NSApplication.shared.delegate = shared
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }

    /// A copy from before F13 got its new identifier counts as another app, so macOS would let both run.
    private static func quitOldCopy() {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Move.oldID) {
            app.terminate()
            // Five seconds to end by itself, then one more after it was forced to.
            for tenth in 0..<60 where kill(app.processIdentifier, 0) == 0 {
                if tenth == 50 { app.forceTerminate() }
                usleep(100_000)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isQuiet = startedQuietly
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        motion.$position.sink { [item] in item.button?.image = Logo.menuBarImage($0) }.store(in: &watching)
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateIcon() }.store(in: &watching)
        updateIcon()
        panel.delegate = self
        model.closeWindow = { [weak self] in self?.hide() }
        model.start()
        // The menu bar places the icon a moment after launch, and the window hangs under it.
        if !isQuiet { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.show() } }
    }

    /// Opened again from Finder or Spotlight.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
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

    private func updateIcon() {
        motion.move(to: model.waiting != nil ? Logo.waiting : !model.inUse.isEmpty ? Logo.full : Logo.empty)
        item.button?.setAccessibilityLabel("F13: \(model.inUse.count) in use")
    }

    // MARK: - Window

    @objc private func toggle() {
        if panel.isVisible { return hide() }
        // The click on the icon may already have closed the window by taking the keyboard from it.
        if .now - lastClosed > .milliseconds(200) { show() }
    }

    private func show() {
        guard !panel.isVisible else { return panel.makeKeyAndOrderFront(nil) }
        guard let icon = item.button?.window?.frame, let screen = item.button?.window?.screen ?? .main else { return }
        model.opened()
        panel.open(below: icon, on: screen)
    }

    private func hide() {
        guard panel.isVisible else { return }
        lastClosed = .now
        panel.orderOut(nil)
        model.closed()
    }

    /// Clicking elsewhere takes the keyboard away from the window, so it can no longer wait for a key.
    func windowDidResignKey(_ notification: Notification) { hide() }
}

/// The window under the menu bar icon. It takes key presses without making F13 the app in front.
private final class Panel: NSPanel {
    init(model: AppModel) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let shape = RoundedRectangle(cornerRadius: 12)
        contentViewController = NSHostingController(rootView: PanelView(model: model).clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)))
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        // Panels hide by default when another app comes to the front.
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }

    func open(below icon: NSRect, on screen: NSScreen) {
        guard let size = contentViewController?.view.fittingSize else { return }
        let area = screen.visibleFrame
        let x = min(max(icon.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
        setFrame(NSRect(x: x, y: min(icon.minY, area.maxY) - 6 - size.height, width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)
        invalidateShadow()
    }
}
