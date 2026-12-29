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
        // Before anything else: Claude's program sets no keys, shows nothing and leaves the open app alone.
        switch MCPMode.asked(CommandLine.arguments) {
        case .yes: MCPMode.run { ClaudeMode.app() }
        case .wrongly:
            FileHandle.standardError.write(Data("F13: --mcp takes no other arguments.\n".utf8))
            exit(64)
        case .no: break
        }
        // With the old identifier macOS takes F13 for another app.
        OneCopy.keep([Move.oldID, Bundle.main.bundleIdentifier ?? ""])
        Move.settings(to: .standard)
        NSApplication.shared.delegate = shared
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isQuiet = startedQuietly
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: .leftMouseDown)
        motion.$position.sink { [item] in item.button?.image = Logo.menuBarImage($0) }.store(in: &watching)
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.modelChanged() }.store(in: &watching)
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

    private func modelChanged() {
        updateIcon()
        if let news = model.news() { AccessibilityNotification.Announcement(news).post() }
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
        model.opened()
        panel.open(below: item.isVisible ? item.button?.window?.frame : nil)
        // The button drops its highlight when the mouse goes up, which ends its own event loop.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { if let self, self.panel.isVisible { self.item.button?.highlight(true) } }
        }
    }

    private func hide() {
        guard panel.isVisible else { return }
        lastClosed = .now
        panel.orderOut(nil)
        item.button?.highlight(false)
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
        // Not on the screen: VoiceOver says it.
        title = "F13"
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

    /// When the content grows or shrinks, such as by the line about connecting Claude, the top edge stays under the icon.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if isVisible, frameRect.origin == self.frame.origin, frameRect.height != self.frame.height {
            frame.origin.y = self.frame.maxY - frameRect.height
        }
        super.setFrame(frame, display: flag)
    }

    func open(below icon: NSRect?) {
        let screens = ([NSScreen.main].compactMap { $0 } + NSScreen.screens).map { WindowPlace.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        guard let size = contentViewController?.view.fittingSize,
              let frame = WindowPlace.frame(for: size, icon: icon, screens: screens) else { return }
        setFrame(frame, display: true)
        makeKeyAndOrderFront(nil)
        invalidateShadow()
    }
}
