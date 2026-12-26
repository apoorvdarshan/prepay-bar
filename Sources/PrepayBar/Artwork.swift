import AppKit

/// The mark is a coin that drains: full after a top-up, empty when credit runs out.
enum Artwork {
    static func menuBarCoin(level: Double, color: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let tint = color ?? .black
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.75, dy: 1.75))
            ring.lineWidth = 1.5
            tint.setStroke()
            ring.stroke()
            let inner = rect.insetBy(dx: 4, dy: 4)
            NSBezierPath(ovalIn: inner).addClip()
            tint.setFill()
            // A sliver stays visible until the balance is really zero.
            let height = level <= 0 ? 0 : max(inner.height * level, 1.5)
            NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: height).fill()
            return true
        }
        image.isTemplate = color == nil
        return image
    }

    static func appIcon(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let unit = size / 1024
            let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
            let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowBlurRadius = 20 * unit
            shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
            shadow.set()
            NSColor(srgbRed: 0.07, green: 0.16, blue: 0.16, alpha: 1).setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()

            let coin = NSRect(x: 252 * unit, y: 252 * unit, width: 520 * unit, height: 520 * unit)
            let cream = NSColor(srgbRed: 0.96, green: 0.94, blue: 0.87, alpha: 1)
            let ring = NSBezierPath(ovalIn: coin)
            ring.lineWidth = 52 * unit
            cream.setStroke()
            ring.stroke()

            let inner = coin.insetBy(dx: 66 * unit, dy: 66 * unit)
            NSBezierPath(ovalIn: inner).addClip()
            let top = inner.minY + inner.height * 0.6
            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: inner.minX, y: inner.minY))
            wave.line(to: NSPoint(x: inner.minX, y: top))
            wave.curve(to: NSPoint(x: inner.maxX, y: top),
                       controlPoint1: NSPoint(x: inner.minX + inner.width * 0.35, y: top + 78 * unit),
                       controlPoint2: NSPoint(x: inner.minX + inner.width * 0.65, y: top - 78 * unit))
            wave.line(to: NSPoint(x: inner.maxX, y: inner.minY))
            wave.close()
            NSColor(srgbRed: 0.24, green: 0.78, blue: 0.62, alpha: 1).setFill()
            wave.fill()
            return true
        }
    }
}
