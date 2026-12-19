// Usage: screenshot FOLDER. Draws the real window and the logo into PNG files, with made-up keyboards.
// No window appears on screen and no real key is touched.
import AppKit
import F13Core
import SwiftUI

final class FakeKeyboard: Keyboard {
    let id = "fake"
    var mapping: [KeyMapping] = []
    var refuses = false
    func write(_ mapping: [KeyMapping]) { if !refuses { self.mapping = mapping } }
}

func picture(_ size: NSSize, _ draw: () -> Void) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

MainActor.assumeIsolated {
    let folder = URL(filePath: CommandLine.arguments[1])
    @MainActor func save(_ bitmap: NSBitmapImageRep, _ name: String) {
        try! bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    @MainActor func panel(_ name: String, dark: Bool = false, keys: [(UInt16, FunctionKey)] = [(57, .f13), (54, .f16)], hovered: FooterButton? = nil, _ act: (AppModel, FakeKeyboard) -> Void = { _, _ in }) {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // A path as the name keeps the settings there and not in the user's own Preferences folder.
        let settings = FileManager.default.temporaryDirectory.appending(path: "F13Screenshot-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: settings) }
        let defaults = UserDefaults(suiteName: settings.appending(path: "settings").path)!
        let keyboard = FakeKeyboard()
        keyboard.mapping = keys.map { KeyMapping(source: SourceKey(keyCode: $0.0)!.usage, target: $0.1.usage) }
        let model = AppModel(defaults: defaults, system: KeyboardSystem { [keyboard] })
        model.refresh()
        act(model, keyboard)
        let view = NSHostingView(rootView: PanelView(model: model, hovered: hovered))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let size = view.fittingSize
        print(name, Int(size.width), "x", Int(size.height))
        let shot = picture(size) {}
        view.cacheDisplay(in: view.bounds, to: shot)
        let margin = 60.0
        save(picture(NSSize(width: size.width + 2 * margin, height: size.height + 2 * margin)) {
            let rect = NSRect(x: margin, y: margin, width: size.width, height: size.height)
            let shape = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -16), blur: 40, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            NSColor.white.set()
            shape.fill()
            context.restoreGState()
            context.saveGState()
            shape.addClip()
            shot.draw(in: rect)
            context.restoreGState()
            NSColor.gray.withAlphaComponent(0.4).set()
            shape.lineWidth = 0.5
            shape.stroke()
        }, name)
        model.cancel()
    }
    panel("screenshot.png")
    panel("waiting.png") { model, _ in model.choose(.f19) }
    panel("dark.png", dark: true)
    panel("empty.png", keys: [])
    for dark in [false, true] {
        panel(dark ? "off-dark.png" : "off.png", dark: dark, hovered: .launch) { model, _ in
            model.autoLaunch = false
            model.autoUpdate = false
        }
    }
    panel("wrong-key.png") { model, _ in
        model.choose(.f19)
        model.pressed(0)
    }
    panel("refused.png") { model, keyboard in
        keyboard.refuses = true
        model.release(.f13)
    }
    panel("login.png") { model, _ in model.message = AppModel.allowLogin }
    panel("blocked.png") { model, _ in model.message = AppModel.blocked }
    panel("damaged.png") { model, _ in model.message = AppModel.damaged }
    panel("ask-login.png") { model, _ in model.message = AppModel.askLogin }
    panel("move.png", hovered: .update) { model, _ in model.updateNote = "Move F13 to Applications to update" }
    // Two keys on one, and the longest names.
    panel("long-names.png", keys: [(57, .f18), (54, .f18), (121, .f14), (76, .f16)])

    // The app icon, then the menu bar logo in its three states: large, and at its real size on light and dark.
    save(picture(NSSize(width: 760, height: 260)) {
        NSColor.white.set()
        NSRect(x: 0, y: 0, width: 760, height: 260).fill()
        Logo.drawAppIcon(in: CGRect(x: 10, y: 10, width: 240, height: 240))
        NSColor.black.set()
        NSRect(x: 270, y: 30, width: 470, height: 40).fill()
        for (index, level) in [Logo.empty, Logo.waiting, Logo.full].enumerated() {
            let x = 290 + 155 * Double(index)
            Logo.drawKey(level, in: CGRect(x: x, y: 150, width: 120, height: 80), color: .black)
            Logo.drawKey(level, in: CGRect(x: x + 48, y: 92, width: 24, height: 14), color: .black)
            Logo.drawKey(level, in: CGRect(x: x + 48, y: 43, width: 24, height: 14), color: .white)
        }
    }, "logo.png")
}
