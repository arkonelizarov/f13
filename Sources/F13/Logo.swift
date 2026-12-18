import AppKit

/// The F13 logo: a black cat whose head is a keycap. Asleep when no key is in use, wide awake while it waits for a
/// key, smiling when at least one is in use. Shared by the app icon and the menu bar.
enum Logo {
    /// Everything in between is drawn too, so the logo can move smoothly.
    static let asleep: CGFloat = 0, waiting: CGFloat = 0.5, happy: CGFloat = 1

    /// The cat is drawn on this grid and scaled to fit.
    private static let grid = CGSize(width: 68, height: 64)

    /// Fits the cat into `rect`, centred, in the current context. The face is see-through.
    static func draw(_ position: CGFloat, in rect: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = min(rect.width / grid.width, rect.height / grid.height)
        context.saveGState()
        context.translateBy(x: rect.midX - grid.width * scale / 2, y: rect.midY - grid.height * scale / 2)
        context.scaleBy(x: scale, y: scale)
        // A layer, so that cutting out the face does not cut through what is behind the logo.
        context.beginTransparencyLayer(auxiliaryInfo: nil)

        let p = min(max(position, 0), 1)
        let open = ramp(p, 0.05, 0.45)     // the eyes open
        let smile = ramp(p, 0.6, 1)

        // The head is a keycap; the ears grow out of its top corners and perk up as the cat wakes.
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        context.setLineJoin(.round)
        context.setLineWidth(6)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 68, height: 50), cornerWidth: 17, cornerHeight: 17, transform: nil))
        context.fillPath()
        for side: CGFloat in [-1, 1] {
            context.move(to: CGPoint(x: 34 + side * 31, y: 28))
            context.addLine(to: CGPoint(x: 34 + side * 31, y: 57 + 4 * open))
            context.addLine(to: CGPoint(x: 34 + side * 10, y: 46))
            context.closePath()
            context.drawPath(using: .fillStroke)
        }

        context.setBlendMode(.clear)
        let eye = CGSize(width: 15 - open + smile, height: 4.5 + 13.5 * open - 1.5 * smile)
        for side: CGFloat in [-1, 1] {
            context.addPath(pill(CGRect(center: CGPoint(x: 34 + side * 16, y: 24 + 3 * open + 2 * smile), width: eye.width, height: eye.height)))
            context.fillPath()
        }
        if smile > 0 {
            // A cat's mouth: two small curves side by side.
            context.setLineCap(.round)
            context.setLineWidth(3.8 * smile)
            context.move(to: CGPoint(x: 34 - 8 * smile, y: 12.5))
            context.addQuadCurve(to: CGPoint(x: 34, y: 13), control: CGPoint(x: 34 - 4 * smile, y: 13 - 8 * smile))
            context.addQuadCurve(to: CGPoint(x: 34 + 8 * smile, y: 12.5), control: CGPoint(x: 34 + 4 * smile, y: 13 - 8 * smile))
            context.strokePath()
        }

        // Upright pupils.
        context.setBlendMode(.normal)
        if open > 0 {
            for side: CGFloat in [-1, 1] {
                let centre = CGPoint(x: 34 + side * 16, y: 24 + 3 * open + 2 * smile)
                context.addPath(pill(CGRect(center: centre, width: 5 * open, height: 12 * open - smile)))
                context.fillPath()
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func pill(_ rect: CGRect) -> CGPath {
        let radius = min(rect.width, rect.height) / 2
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    /// Goes smoothly from 0 to 1 while `value` goes from `start` to `end`.
    private static func ramp(_ value: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
        let t = min(max((value - start) / (end - start), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// A template image, so macOS tints it for light and dark menu bars.
    static func menuBarImage(_ position: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { bounds in
            draw(position, in: bounds, color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The lime of superdone.co.
    static let lime = NSColor(srgbRed: 208 / 255, green: 1, blue: 0, alpha: 1)

    /// App icon on Apple's 1024 grid (824 pt body).
    static func drawAppIcon(in bounds: CGRect) {
        let unit = bounds.width / 1024
        let body = bounds.insetBy(dx: 100 * unit, dy: 100 * unit)
        lime.set()
        NSBezierPath(roundedRect: body, xRadius: 185 * unit, yRadius: 185 * unit).fill()
        draw(happy, in: body.insetBy(dx: 142 * unit, dy: 142 * unit), color: .black)
    }
}

private extension CGRect {
    init(center: CGPoint, width: CGFloat, height: CGFloat) {
        self.init(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }
}
