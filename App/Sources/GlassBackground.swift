import AppKit

/// Puts a view on Apple's Liquid Glass (NSGlassEffectView, macOS 26 and later), or on the standard
/// blurred material on older systems. Both follow the Reduce Transparency setting by themselves;
/// the wheel and messages also add an opaque backing when it is on.
///
/// The class is looked up by name because the installed Xcode's SDK (15.4) predates it. Only its
/// documented properties are used: contentView and cornerRadius.
enum GlassBackground {
    static var isLiquidGlassAvailable: Bool { glassClass != nil }

    private static var glassClass: NSView.Type? {
        guard #available(macOS 26.0, *) else { return nil }
        guard let type = NSClassFromString("NSGlassEffectView") as? NSView.Type,
              type.instancesRespond(to: NSSelectorFromString("setContentView:")),
              type.instancesRespond(to: NSSelectorFromString("setCornerRadius:")) else { return nil }
        return type
    }

    static func wrap(_ content: NSView, cornerRadius: CGFloat) -> NSView {
        if let glassClass {
            let glass = glassClass.init(frame: content.frame)
            glass.setValue(cornerRadius, forKey: "cornerRadius")
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let material = NSVisualEffectView(frame: content.frame)
        material.material = .popover
        material.state = .active
        material.maskImage = roundedMask(cornerRadius)
        content.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            content.topAnchor.constraint(equalTo: material.topAnchor),
            content.bottomAnchor.constraint(equalTo: material.bottomAnchor),
        ])
        return material
    }

    /// Changes the size of a view made by `wrap`; its content follows.
    static func resize(_ glass: NSView, to frame: NSRect, cornerRadius: CGFloat) {
        glass.frame = frame
        if let material = glass as? NSVisualEffectView {
            material.maskImage = roundedMask(cornerRadius)
        } else {
            glass.setValue(cornerRadius, forKey: "cornerRadius")
        }
    }

    private static func roundedMask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
