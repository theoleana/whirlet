import AppKit
import ConverterCore

/// A picture or text that was copied in any app, written to a private folder so that the converters can use it like any file.
/// The folder goes as soon as nobody holds on to this any more. If the app is stopped before that, it goes at the next start.
final class CopiedItem {
    enum Kind { case picture, text, files }

    let file: URL
    /// Such as "1280 × 800", or how the text begins.
    let words: String
    let picture: NSImage?
    private let folder: URL
    /// For results that are only pasted and never saved.
    var results: URL { folder.appendingPathComponent("Results", isDirectory: true) }
    var title: String { file.deletingPathExtension().lastPathComponent }

    /// True if this is only in the private folder, and goes with it.
    func holds(_ url: URL) -> Bool { url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Only looks at which types there are, never at what was copied, so macOS has no reason to ask and nothing is read by accident.
    static func kind(_ types: [NSPasteboard.PasteboardType]?) -> Kind? {
        guard let types else { return nil }
        // Password apps mark what they copy, and a promised file doesn't exist yet.
        guard !types.contains(where: { ["org.nspasteboard.ConcealedType", "com.apple.pasteboard.promised-file-url"].contains($0.rawValue) }) else { return nil }
        // Finder adds the name as text and the icon as a picture.
        if types.contains(where: { $0 == .fileURL || $0.rawValue == "NSFilenamesPboardType" }) { return .files }
        let hasText = types.contains(.string), hasPicture = types.contains { [.png, .tiff, jpeg].contains($0) }
        // Word and Excel add a picture of the text. Browsers add the address of a picture, but never formatted text.
        if hasText, !hasPicture || types.contains(.rtf) { return .text }
        return hasPicture ? .picture : nil
    }

    private static let jpeg = NSPasteboard.PasteboardType("public.jpeg")

    /// The files that were copied in Finder, as long as they are still there. Like `init`, not on the main thread.
    static func files(from pasteboard: NSPasteboard) -> [URL] {
        guard kind(pasteboard.types) == .files else { return [] }
        return WheelView.files(on: pasteboard).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Nil for files, or if there is nothing usable or macOS doesn't allow it. macOS may ask first, so not on the main thread.
    init?(from pasteboard: NSPasteboard) {
        guard let kind = Self.kind(pasteboard.types) else { return nil }
        let data: Data, name: String
        switch kind {
        case .files: return nil
        case .text:
            guard let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            (data, name, picture) = (Data(text.utf8), "Copied text.txt", nil)
            words = String(text.split(whereSeparator: \.isWhitespace).prefix(12).joined(separator: " ").prefix(80))
        case .picture:
            let given = [(NSPasteboard.PasteboardType.png, "png"), (Self.jpeg, "jpg"), (.tiff, "png")].lazy.compactMap { type, ending in pasteboard.data(forType: type).map { (type, ending, $0) } }.first
            guard let (type, ending, raw) = given, let bitmap = NSBitmapImageRep(data: raw), bitmap.pixelsWide > 0,
                  let ready = type == .tiff ? bitmap.representation(using: .png, properties: [:]) : raw else { return nil }
            (data, name) = (ready, "Copied picture.\(ending)")
            words = "\(bitmap.pixelsWide) × \(bitmap.pixelsHigh)"
            let small = NSImage(size: Look.fitted(NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)), in: NSRect(x: 0, y: 0, width: 46, height: 32)).size, flipped: false) { bitmap.draw(in: $0) }
            picture = small
        }
        folder = TemporaryFolder.new()
        file = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Results"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file)
        } catch { return nil }
    }

    /// Where a result can be saved: it has no original to be next to.
    static func place(_ chosen: URL?) -> URL? {
        ([chosen] + [.downloadsDirectory, .desktopDirectory].map { FileManager.default.urls(for: $0, in: .userDomainMask).first }).compactMap { $0 }
            .first { FileManager.default.isWritableFile(atPath: $0.path) }
    }

    /// Makes results ready to paste: words as words, a picture as a picture and as a file, and everything else as files.
    /// True if the files must stay where they are for that.
    @discardableResult static func copy(_ files: [URL], to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        if files.count == 1, let file = files.first {
            let type = file.pathExtension.lowercased()
            if ["txt", "md", "csv"].contains(type), let text = try? String(contentsOf: file, encoding: .utf8) {
                pasteboard.setString(text, forType: .string)
                return false
            }
            if let picture = ["png": NSPasteboard.PasteboardType.png, "jpg": jpeg, "jpeg": jpeg][type], let data = try? Data(contentsOf: file) {
                let item = NSPasteboardItem()
                item.setString(file.absoluteString, forType: .fileURL)
                item.setData(data, forType: picture)
                pasteboard.writeObjects([item])
                return true
            }
        }
        pasteboard.writeObjects(files.map { $0 as NSURL })
        return true
    }
}

/// Above the wheel: which copied thing it is about.
final class CopiedLabel: FloatingPanel {
    static let size = NSSize(width: 214, height: 50)
    let label = CopiedLabelView(frame: NSRect(origin: .zero, size: CopiedLabel.size))

    init() {
        super.init(size: Self.size)
        contentView = GlassBackground.wrap(label, cornerRadius: Self.size.height / 2)
        hasShadow = true
        ignoresMouseEvents = true
    }

    static func place(wheel: NSPoint, fullRadius: CGFloat, inside area: NSRect) -> NSPoint {
        let away = fullRadius + 12, above = wheel.y + away
        let y = above + size.height <= area.maxY ? above : max(area.minY, wheel.y - away - size.height)
        return NSPoint(x: min(max(wheel.x - size.width / 2, area.minX), area.maxX - size.width), y: y)
    }

    func show(_ title: String, _ words: String, _ picture: NSImage?, wheel: NSPoint, fullRadius: CGFloat, inside area: NSRect) {
        (label.title, label.words, label.picture) = (title, words, picture)
        label.needsDisplay = true
        setFrameOrigin(Self.place(wheel: wheel, fullRadius: fullRadius, inside: area))
        orderFrontRegardless()
        invalidateShadow()
        fadeIn()
    }

    func disappear() {
        orderOut(nil)
        (label.title, label.words, label.picture) = ("", "", nil)
    }
}

final class CopiedLabelView: NSView {
    var title = "", words = "", picture: NSImage?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, corner = bounds.height / 2, box = NSRect(x: 18, y: 9, width: 46, height: 32)
        Look.theme.glass.withAlphaComponent(Look.isOpaqueWanted ? 1 : isDark ? 0.26 : 0.40).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner).fill()
        if let picture { Look.drawPicture(picture, in: box, alpha: 1) } else if let icon = Look.icon("text.alignleft", 20, .regular, .labelColor) {
            icon.draw(in: NSRect(x: box.midX - icon.size.width / 2, y: box.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
        }
        Look.drawLine(title, size: 13, weight: .medium, .labelColor, in: NSRect(x: 74, y: 24, width: bounds.width - 92, height: 17), .left)
        Look.drawLine(words, size: 11, weight: .regular, .secondaryLabelColor, in: NSRect(x: 74, y: 9, width: bounds.width - 92, height: 15), .left, shortened: .byTruncatingTail)
        (Look.isContrastWanted ? NSColor.labelColor : NSColor(white: 1, alpha: isDark ? 0.28 : 0.75)).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5).stroke()
    }
}
