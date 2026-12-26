import AppKit

/// The logo is a duck. There is no deeper meaning.
enum Artwork {
    /// In the menu bar the duck is one colour, with its eye and wing cut out.
    static func menuBarDuck(color: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 16), flipped: true) { rect in
            let scale = rect.width / 960
            let move = NSAffineTransform()
            move.scale(by: scale)
            move.translateX(by: -148, yBy: -281)
            move.concat()
            (color ?? .black).setFill()
            body.fill()
            NSBezierPath(roundedRect: NSRect(x: 890, y: 488, width: 214, height: 104), xRadius: 52, yRadius: 52).fill()
            let context = NSGraphicsContext.current!
            context.compositingOperation = .clear
            NSBezierPath(ovalIn: NSRect(x: 762, y: 408, width: 96, height: 96)).fill()
            let wing = wing
            wing.lineWidth = 62
            wing.stroke()
            return true
        }
        image.isTemplate = color == nil
        return image
    }

    static func appIcon(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let unit = size / 1024
            let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
            let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowBlurRadius = 20 * unit
            shadow.shadowOffset = NSSize(width: 0, height: 10 * unit)
            shadow.set()
            NSColor(srgbRed: 0.992, green: 0.773, blue: 0.176, alpha: 1).setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()

            let move = NSAffineTransform()
            move.translateX(by: 512 * unit, yBy: 512 * unit)
            move.scale(by: 0.68 * unit)
            move.translateX(by: -628, yBy: -650)
            move.concat()
            let ink = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)
            NSColor.white.setFill()
            body.fill()
            NSColor(srgbRed: 0.988, green: 0.502, blue: 0.086, alpha: 1).setFill()
            bill.fill()
            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: 824, y: 462, width: 44, height: 44)).fill()
            ink.setStroke()
            wing.stroke()
            return true
        }
    }

    // MARK: The duck, y pointing down

    private static var body: NSBezierPath {
        path(NSPoint(x: 544, y: 569), [
            (503, 430, 600, 288, 763, 288), (880, 288, 965, 375, 965, 487), (965, 555, 935, 615, 887, 657),
            (912, 690, 928, 733, 928, 780), (928, 920, 800, 1010, 560, 1010), (330, 1010, 196, 925, 196, 759),
            (175, 725, 163, 700, 163, 662), (163, 625, 185, 581, 210, 581), (230, 581, 250, 628, 302, 628),
            (350, 628, 420, 569, 544, 569),
        ])
    }

    private static var bill: NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: 890, y: 500, width: 202, height: 72), xRadius: 36, yRadius: 36)
    }

    private static var wing: NSBezierPath {
        let wing = path(NSPoint(x: 359, y: 774), [(440, 832, 560, 832, 642, 750)])
        wing.lineWidth = 25
        wing.lineCapStyle = .round
        return wing
    }

    private static func path(_ start: NSPoint, _ curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: start)
        for curve in curves {
            path.curve(to: NSPoint(x: curve.4, y: curve.5), controlPoint1: NSPoint(x: curve.0, y: curve.1),
                       controlPoint2: NSPoint(x: curve.2, y: curve.3))
        }
        return path
    }
}
