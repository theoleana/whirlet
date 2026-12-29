import AppKit

/// The pinwheel of docs/images/logo.svg in one colour, for the menu bar. While something is being converted, it is cut out of a disc.
/// A template image, so macOS colours it to suit the menu bar.
enum MenuBarIcon {
    static let size = NSSize(width: 18, height: 18)

    static func image(isWorking: Bool, isDevelopment: Bool = Build.isDevelopment) -> NSImage {
        let image = NSImage(size: size, flipped: true) { area in
            draw(in: area, isWorking: isWorking, isDevelopment: isDevelopment)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = isWorking ? "\(Build.name), working" : Build.name
        return image
    }

    /// The logo's blade, in its units: the middle of the wheel is at 0, 0 and y points down.
    private static let blade: NSBezierPath = {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: -13))
        path.curve(to: NSPoint(x: 50, y: -40), controlPoint1: NSPoint(x: 6, y: -34), controlPoint2: NSPoint(x: 26, y: -48))
        path.curve(to: NSPoint(x: 12.4, y: -4), controlPoint1: NSPoint(x: 44, y: -20), controlPoint2: NSPoint(x: 30, y: -8))
        path.appendArc(withCenter: .zero, radius: 13, startAngle: -18, endAngle: -90, clockwise: true)
        path.close()
        return path
    }()

    private static func draw(in area: NSRect, isWorking: Bool, isDevelopment: Bool) {
        let blades = (0..<5).map { index in
            let copy = blade.copy() as! NSBezierPath
            copy.transform(using: AffineTransform(rotationByDegrees: CGFloat(index) * 72))
            return copy
        }
        let bounds = blades.dropFirst().reduce(blades[0].bounds) { $0.union($1.bounds) }
        // Working: a disc with the pinwheel cut out of it.
        let side = min(area.width, area.height), scale = side * (isWorking ? 0.76 : 0.96) / max(bounds.width, bounds.height)
        var fit = AffineTransform(translationByX: area.midX, byY: area.midY)
        fit.scale(scale)
        fit.translate(x: -bounds.midX, y: -bounds.midY)
        NSColor.black.set()
        if isWorking { NSBezierPath(ovalIn: area.insetBy(dx: side * 0.02, dy: side * 0.02)).fill() }
        NSGraphicsContext.current?.compositingOperation = isWorking ? .destinationOut : .sourceOver
        for blade in blades {
            blade.transform(using: fit)
            blade.fill()
        }
        if isDevelopment {
            let middle = fit.transform(NSPoint.zero), radius = 7 * scale
            NSBezierPath(ovalIn: NSRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)).fill()
        }
    }
}
