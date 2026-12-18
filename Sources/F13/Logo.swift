import AppKit

/// The F13 logo: the letters F13, drawn here rather than set in a font. In the menu bar they sit on a key that fills
/// up: empty when no key is in use, half full while it waits for a key, full when at least one is in use.
enum Logo {
    /// How full the key is. Everything in between is drawn too, so it can move smoothly.
    static let empty: CGFloat = 0, waiting: CGFloat = 0.5, full: CGFloat = 1

    /// The size of the letters, including the thickness of their lines.
    private static let letters = CGSize(width: 104, height: 57)
    private static let weight: CGFloat = 13

    /// Adds the lines of F, 1 and 3, with the lower left corner of the letters at the origin.
    private static func addLetters(to context: CGContext) {
        let low = weight / 2, high = letters.height - weight / 2, middle = letters.height / 2
        // F
        context.move(to: CGPoint(x: low, y: low))
        context.addLine(to: CGPoint(x: low, y: high))
        context.addLine(to: CGPoint(x: low + 21, y: high))
        context.move(to: CGPoint(x: low, y: middle - 1))
        context.addLine(to: CGPoint(x: low + 17, y: middle - 1))
        // 1
        context.move(to: CGPoint(x: 43, y: high - 8))
        context.addLine(to: CGPoint(x: 54, y: high))
        context.addLine(to: CGPoint(x: 54, y: low))
        // 3: two round bowls that meet in the middle
        let bowl = (high - low) / 4
        let turn = letters.width - weight / 2 - bowl
        context.move(to: CGPoint(x: 75, y: high))
        context.addLine(to: CGPoint(x: turn, y: high))
        context.addArc(center: CGPoint(x: turn, y: high - bowl), radius: bowl, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
        context.addLine(to: CGPoint(x: 80, y: middle))
        context.move(to: CGPoint(x: turn, y: middle))
        context.addArc(center: CGPoint(x: turn, y: low + bowl), radius: bowl, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
        context.addLine(to: CGPoint(x: 75, y: low))
    }

    /// Fits the letters into `rect`, centred, in the current context.
    static func draw(in rect: CGRect, color: NSColor, blend: CGBlendMode = .normal) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = min(rect.width / letters.width, rect.height / letters.height)
        context.saveGState()
        context.setBlendMode(blend)
        context.translateBy(x: rect.midX - letters.width * scale / 2, y: rect.midY - letters.height * scale / 2)
        context.scaleBy(x: scale, y: scale)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(weight)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        addLetters(to: context)
        context.strokePath()
        context.restoreGState()
    }

    /// The key with the letters on it. Below `level` the key is filled and the letters are see-through.
    static func drawKey(_ level: CGFloat, in rect: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let unit = rect.height / 18
        func key(_ inset: CGFloat) -> CGPath {
            let radius = (5 - inset) * unit
            return CGPath(roundedRect: rect.insetBy(dx: inset * unit, dy: inset * unit), cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        context.saveGState()
        // A layer, so that the letters do not cut through what is behind the logo.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(color.cgColor)
        context.addPath(key(0))
        context.addPath(key(1.5))
        context.fillPath(using: .evenOdd)
        context.saveGState()
        // Reaches under the edge, so no thin line shows between them.
        context.addPath(key(0.75))
        context.clip()
        context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * min(max(level, 0), 1)))
        context.restoreGState()
        draw(in: rect.insetBy(dx: 3.6 * unit, dy: 3.4 * unit), color: color, blend: .xor)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// A template image, so macOS tints it for light and dark menu bars.
    static func menuBarImage(_ level: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 14), flipped: false) { bounds in
            drawKey(level, in: bounds, color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The lime of superdone.co.
    static let lime = NSColor(srgbRed: 208 / 255, green: 1, blue: 0, alpha: 1)

    /// App icon on Apple's 1024 grid (824 pt body). Tiny icons get larger letters.
    static func drawAppIcon(in bounds: CGRect) {
        let unit = bounds.width / 1024
        let isTiny = bounds.width <= 32
        let body = bounds.insetBy(dx: (isTiny ? 32 : 100) * unit, dy: (isTiny ? 32 : 100) * unit)
        lime.set()
        NSBezierPath(roundedRect: body, xRadius: body.width * 0.2245, yRadius: body.width * 0.2245).fill()
        draw(in: body.insetBy(dx: (isTiny ? 70 : 112) * unit, dy: 0), color: .black)
    }
}
