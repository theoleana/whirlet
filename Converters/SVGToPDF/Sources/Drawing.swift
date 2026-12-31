import ConverterCore
import CoreGraphics
import Foundation

/// An SVG that can't reach anything outside itself: linked pictures from its own folder are put inside it, and other links are removed.
struct Drawing {
    let data: Data
    /// In the drawing's own units.
    let size: CGSize
    /// In points.
    let pageSize: CGSize
    let note: String?

    init(_ file: URL) throws {
        guard let contents = try? Data(contentsOf: file) else { throw ConversionError.unreadable("it can't be read") }
        guard !contents.isEmpty else { throw ConversionError.empty }
        guard let document = try? XMLDocument(data: contents, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]),
              let root = document.rootElement(), root.localName == "svg" else { throw ConversionError.notADrawing }
        document.dtd = nil

        var leftOut = 0
        let folder = file.deletingLastPathComponent().resolvingSymlinksInPath()
        var waiting = [root]
        while let element = waiting.popLast() {
            waiting += (element.children ?? []).compactMap { $0 as? XMLElement }
            for link in element.attributes ?? [] where link.localName == "href" {
                let target = (link.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if target.hasPrefix("#") || target.lowercased().hasPrefix("data:") { continue }
                let isPicture = ["image", "feImage"].contains(element.localName ?? "")
                if isPicture, let inside = Self.picture(target, in: folder) {
                    link.stringValue = inside
                } else {
                    if let name = link.name { element.removeAttribute(forName: name) }
                    if isPicture { leftOut += 1 }
                }
            }
        }

        let box = (root.attribute(forName: "viewBox")?.stringValue ?? "").split(whereSeparator: { " ,\n\t\r".contains($0) }).compactMap { Double($0) }
        let shape = box.count == 4 && box[2] > 0 && box[3] > 0 && box[2].isFinite && box[3].isFinite ? CGSize(width: box[2], height: box[3]) : nil
        let width = Length(root.attribute(forName: "width")?.stringValue), height = Length(root.attribute(forName: "height")?.stringValue)
        switch (width?.points, height?.points) {
        case (let width?, let height?): size = CGSize(width: width, height: height)
        case (let width?, nil): size = CGSize(width: width, height: shape.map { width * $0.height / $0.width } ?? width)
        case (nil, let height?): size = CGSize(width: shape.map { height * $0.width / $0.height } ?? height, height: height)
        // What browsers do for a drawing that says nothing at all.
        case (nil, nil): size = shape ?? CGSize(width: 300, height: 150)
        }
        // A size in millimetres or inches is meant for paper, so it is kept. Pixels say little: a 24 pixel icon would be a crumb on
        // a page, so those are at least as long as A4. A PDF page can't be longer than 14400.
        let longest = max(size.width, size.height)
        let isForPaper = (width?.isPhysical ?? true) && (height?.isPhysical ?? true) && (width != nil || height != nil)
        let wanted = min(max(longest, isForPaper ? 3 : 842), 14400)
        pageSize = CGSize(width: size.width * wanted / longest, height: size.height * wanted / longest)

        // Without a viewBox a drawing doesn't grow or shrink with its frame, but is cut off.
        if shape == nil {
            func pixels(_ points: CGFloat) -> String { "\(Double(points) / 0.75)" }
            let own = width == nil && height == nil ? "0 0 300 150" : "0 0 \(pixels(size.width)) \(pixels(size.height))"
            root.removeAttribute(forName: "viewBox")
            root.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: own) as! XMLNode)
        }
        data = document.xmlData
        note = leftOut == 0 ? nil : leftOut == 1 ? "1 linked picture was left out" : "\(leftOut) linked pictures were left out"
    }

    /// "210mm", "24" or "24px". Percentages and other relative sizes say nothing here.
    struct Length {
        let points: Double
        let isPhysical: Bool

        init?(_ text: String?) {
            let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let units: [(String, Double)] = [("mm", 72 / 25.4), ("cm", 72 / 2.54), ("in", 72), ("pt", 1), ("pc", 12), ("px", 0.75), ("", 0.75)]
            guard let (unit, factor) = units.first(where: { text.hasSuffix($0.0) || $0.0.isEmpty }),
                  let value = Double(text.dropLast(unit.count)), value > 0, value.isFinite else { return nil }
            points = value * factor
            isPhysical = factor != 0.75
        }
    }

    /// A linked picture as text that goes inside the drawing, or nil if it isn't a picture in the same folder or below.
    private static func picture(_ target: String, in folder: URL) -> String? {
        let types = ["png": "png", "jpg": "jpeg", "jpeg": "jpeg", "gif": "gif", "webp": "webp"]
        let url = URL(string: target, relativeTo: folder.appendingPathComponent("x")) ?? folder.appendingPathComponent(target)
        guard url.isFileURL, let type = types[url.pathExtension.lowercased()] else { return nil }
        // Follow links first, so that one can't lead out of the folder.
        let real = url.standardizedFileURL.resolvingSymlinksInPath()
        guard real.path.hasPrefix(folder.path + "/"), let facts = try? real.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              facts.isRegularFile == true, facts.fileSize ?? .max < 50_000_000, let data = try? Data(contentsOf: real) else { return nil }
        return "data:image/\(type);base64,\(data.base64EncodedString())"
    }
}
