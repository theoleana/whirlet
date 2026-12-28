import AppKit
import ConverterRegistry
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// Saves pictures of the real composited wheel over different backgrounds. Runs only with SNAPSHOT_DIR set.
/// The windows sit beyond the edge of the screen and only this process's own windows are captured.
final class WheelSnapshots: XCTestCase {
    func testSnapshots() throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        _ = NSApplication.shared
        let segments = Catalog(ConverterRegistry.allConverters).options(for: ["a", "b"].map { URL(fileURLWithPath: "/\($0).pdf") })
        for background in Background.allCases {
            for highlight in [WheelGeometry.Hit.outside, .segment(0)] {
                let wheel = WheelView(segments: segments)
                wheel.faceForTesting.highlighted = highlight
                try capture(wheel, over: background, to: "\(folder)/wheel-\(background)-\(highlight == .outside ? "plain" : "hot").png")
            }
        }
        for (name, few) in [("none", []), ("one", [.pdf]), ("two", [.pdf, segments.last!]), ("five", Array(segments.prefix(5)))] {
            try capture(WheelView(segments: few), over: .light, to: "\(folder)/count-\(name).png")
        }
        let opaque = WheelView(segments: segments)
        opaque.faceForTesting.isOpaqueWanted = { true }
        try capture(opaque, over: .stripes, to: "\(folder)/wheel-reduce-transparency.png")
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for background in Background.allCases {
                let wheel = WheelView(segments: segments)
                wheel.appearance = NSAppearance(named: name)
                try capture(wheel, over: background, to: "\(folder)/\(name == .aqua ? "lightmode" : "darkmode")-\(background).png")
            }
        }
        let message = MessagePanel.makeView(
            Feedback(title: "Saved 1 of 2 files", details: ["notes.zip: this type of file isn't supported"], isFailure: true),
            symbol: "exclamationmark.triangle.fill")
        message.setFrameSize(message.fittingSize)
        try capture(message, over: .stripes, to: "\(folder)/message.png")
        try finish()
    }

    private enum Background: CaseIterable { case light, dark, stripes }

    private final class BackgroundView: NSView {
        var kind = Background.light
        override func draw(_ dirtyRect: NSRect) {
            (kind == .dark ? NSColor(white: 0.08, alpha: 1) : .white).setFill()
            bounds.fill()
            guard kind == .stripes else { return }
            for (i, color) in [NSColor.systemRed, .black, .systemYellow, .systemTeal, .white, .systemPurple].enumerated() {
                color.setFill()
                for k in 0..<4 { NSRect(x: CGFloat(i + k * 6) * 24, y: 0, width: 24, height: bounds.height).fill() }
            }
        }
    }

    private var pending: [(front: NSWindow, back: NSWindow, path: String)] = []

    private func capture(_ view: NSView, over background: Background, to path: String) throws {
        let size = NSSize(width: view.frame.width + 40, height: view.frame.height + 40)
        let origin = NSPoint(x: -9000 + CGFloat(pending.count % 6) * 400, y: -9000 + CGFloat(pending.count / 6) * 400)
        let back = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let backView = BackgroundView(frame: NSRect(origin: .zero, size: size))
        backView.kind = background
        back.contentView = backView
        back.isReleasedWhenClosed = false
        let front = FloatingPanel(size: view.frame.size)
        front.contentView = view
        front.setFrameOrigin(NSPoint(x: origin.x + 20, y: origin.y + 20))
        back.orderFrontRegardless()
        front.orderFrontRegardless()
        pending.append((front, back, path))
    }

    /// All windows settle together, then each pair is captured.
    private func finish() throws {
        defer { pending.forEach { $0.front.orderOut(nil); $0.back.orderOut(nil) } }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        // Newer SDKs hide this function from Swift, but the system still provides it.
        typealias Capture = @convention(c) (CGRect, CFArray, CGWindowImageOption) -> Unmanaged<CGImage>?
        let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"))
        for (front, back, path) in pending {
        var ids: [UnsafeRawPointer?] = [front, back].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let list = try XCTUnwrap(CFArrayCreate(nil, &ids, ids.count, nil))
        let image = try XCTUnwrap(unsafeBitCast(symbol, to: Capture.self)(.null, list, [.bestResolution])).takeRetainedValue()
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
    }
}
