import ConverterCore
import CoreGraphics
import Foundation
import ImageIO

/// Drawings such as logos and icons, as a sharp picture with a transparent background.
struct SVGToPNG: FileConverter {
    let info = ConverterInfo(id: "svg-to-png", option: .png, accepts: ["svg"], produces: ["png"], tools: [SVG.resvg])

    func convert(_ file: URL, job: Job) throws -> Output {
        let drawing = try SVG(file)
        // Icons are often only 24 wide on paper, which would make a useless picture.
        let result = try drawing.png(longest: Int(min(max(drawing.longestSide ?? 0, 2048), 8192)), job: job)
        return Output(url: try job.save(result, beside: file, type: "png"), note: drawing.note)
    }
}

/// An SVG that can't reach anything outside itself: linked pictures from its own folder are put inside it, and all other links are removed.
struct SVG {
    static let resvg = Tool.bundled(folder: "Photos", name: "resvg", path: "resvg")

    /// What the drawing program gets.
    let data: Data
    private let isWide: Bool
    /// In the drawing's own units, if it says.
    let longestSide: Double?
    let note: String?

    init(_ file: URL) throws {
        guard try PhotoResult.size(of: file) > 0 else { throw ConversionError.empty }
        guard let document = try? XMLDocument(contentsOf: file, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]),
              let root = document.rootElement(), root.localName == "svg" else { throw ConversionError.damaged }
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
        data = document.xmlData
        note = leftOut == 0 ? nil : leftOut == 1 ? "1 linked picture was left out" : "\(leftOut) linked pictures were left out"

        func number(_ name: String) -> Double? {
            guard var text = root.attribute(forName: name)?.stringValue?.trimmingCharacters(in: .whitespaces) else { return nil }
            if text.hasSuffix("px") { text.removeLast(2) }
            return Double(text).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        }
        let box = (root.attribute(forName: "viewBox")?.stringValue ?? "").split(whereSeparator: { " ,\n\t".contains($0) }).compactMap { Double($0) }
        let shape = box.count == 4 && box[2] > 0 && box[3] > 0 ? (box[2], box[3]) : nil
        let size: (Double, Double)?
        switch (number("width"), number("height")) {
        case (let width?, let height?): size = (width, height)
        case (let width?, nil): size = shape.map { (width, width * $0.1 / $0.0) }
        case (nil, let height?): size = shape.map { (height * $0.0 / $0.1, height) }
        case (nil, nil): size = shape
        }
        longestSide = size.map { max($0.0, $0.1) }
        isWide = size.map { $0.0 >= $0.1 } ?? true
    }

    func png(longest: Int, job: Job) throws -> Data {
        try job.withTemporaryFolder { folder in
            let input = folder.appendingPathComponent("in.svg"), result = folder.appendingPathComponent("out.png")
            try data.write(to: input)
            let run = try job.run(Self.resvg.locate(), [isWide ? "-w" : "-h", String(longest), input.path, result.path], timeout: 120)
            guard run.status == 0, let png = try? Data(contentsOf: result), !png.isEmpty else { throw ConversionError.svgFailed }
            return png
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

extension ConversionError {
    static let svgFailed = ConversionError("the drawing couldn't be read")
}
