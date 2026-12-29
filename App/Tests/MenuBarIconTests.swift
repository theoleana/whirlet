import AppKit
import XCTest
@testable import FileConverter

final class MenuBarIconTests: XCTestCase {
    private func bitmap(_ size: NSSize, _ draw: () -> Void) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    /// How much of the icon is covered, 0 to 1.
    private func ink(_ image: NSImage) -> Double {
        let pixels = bitmap(NSSize(width: 36, height: 36)) { image.draw(in: NSRect(x: 0, y: 0, width: 36, height: 36)) }
        return (0..<36 * 36).reduce(0) { $0 + Double(pixels.colorAt(x: $1 % 36, y: $1 / 36)!.alphaComponent) } / (36 * 36)
    }

    func testIdleAndWorking() {
        let idle = MenuBarIcon.image(isWorking: false, isDevelopment: false), working = MenuBarIcon.image(isWorking: true, isDevelopment: false)
        XCTAssertTrue(idle.isTemplate && working.isTemplate)
        XCTAssertGreaterThan(ink(idle), 0.15)
        XCTAssertGreaterThan(ink(working), ink(idle) * 1.2)
        XCTAssertEqual(idle.accessibilityDescription, Build.name)
        XCTAssertEqual(working.accessibilityDescription, "\(Build.name), working")
    }

    /// Makes docs/images/menu-bar-icon.png: ICON_PREVIEW=<file> with this test.
    func testPreview() throws {
        guard let path = ProcessInfo.processInfo.environment["ICON_PREVIEW"] else { throw XCTSkip("only on request") }
        let svg = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/images/logo.svg")
        let logo = try XCTUnwrap(NSImage(contentsOf: svg)), scale = 2.0
        let picture = bitmap(NSSize(width: 720 * scale, height: 320 * scale)) {
            NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
            for (row, isDark) in [false, true].enumerated() {
                let strip = NSRect(x: 0, y: CGFloat(1 - row) * 160, width: 720, height: 160)
                (isDark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
                strip.fill()
                func icon(_ working: Bool, _ side: CGFloat, _ x: CGFloat) {
                    let place = NSRect(x: x, y: strip.midY - side / 2, width: side, height: side)
                    let tinted = NSImage(size: place.size, flipped: false) { area in
                        MenuBarIcon.image(isWorking: working, isDevelopment: false).draw(in: area)
                        (isDark ? NSColor.white : NSColor.black).setFill()
                        area.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: place)
                }
                logo.draw(in: NSRect(x: 30, y: strip.midY - 60, width: 120, height: 120))
                icon(false, 18, 200)
                icon(true, 18, 240)
                icon(false, 120, 310)
                icon(true, 120, 480)
            }
        }
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
