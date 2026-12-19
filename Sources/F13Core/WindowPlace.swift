import CoreGraphics
import Foundation

/// Where the window opens. The menu bar icon may be missing: macOS, or a person, can hide it.
public enum WindowPlace {
    public struct Screen {
        let frame: NSRect
        /// Without the menu bar and the Dock.
        let visible: NSRect

        public init(frame: NSRect, visible: NSRect) { (self.frame, self.visible) = (frame, visible) }
    }

    /// Under the icon, or in the top right corner of the first screen if no screen shows the icon in its menu bar.
    /// Always whole on the screen. Nil without a screen.
    public static func frame(for size: NSSize, icon: NSRect?, screens: [Screen]) -> NSRect? {
        func shows(_ screen: Screen, _ icon: NSRect) -> Bool {
            !icon.isEmpty && screen.frame.contains(NSPoint(x: icon.midX, y: icon.midY)) && icon.maxY >= screen.visible.maxY
        }
        let below = icon.flatMap { icon in screens.first { shows($0, icon) }.map { (icon, $0.visible) } }
        guard let area = below?.1 ?? screens.first?.visible else { return nil }
        let x = below.map { $0.0.midX - size.width / 2 } ?? area.maxX
        let top = min(below?.0.minY ?? area.maxY, area.maxY) - 6
        let corner = NSPoint(x: max(min(x, area.maxX - size.width - 8), area.minX + 8), y: max(top - size.height, area.minY))
        return NSRect(origin: corner, size: size)
    }
}
