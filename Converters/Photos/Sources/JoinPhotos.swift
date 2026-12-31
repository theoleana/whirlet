import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF

/// Puts several photos in one picture, in the order of their names, as Finder sorts them.
struct JoinPhotos: CombiningConverter {
    enum Layout: String { case long, wide, grid }

    let info = ConverterInfo(
        id: "join-photos", option: WheelOption(id: "join-photos", title: "Join photos", symbol: "square.grid.2x2", order: 260,
                                               failureTitle: "Couldn't join {files}", group: .tools, combinedVerb: "Joined"),
        accepts: ImagePDF.types.filter { $0 != "gif" }, produces: ["jpg", "png"],
        settings: [ConverterSetting(id: "gap", title: "Space between photos", choices: [
            .init("standard", "Standard", "thin, in grids only"), .init("small", "Small", "always"), .init("wide", "Wide", "always"),
        ], usual: "standard")])

    /// Compared with the width of a photo.
    private static let gaps = ["small": 0.03, "wide": 0.08]
    let minimumFiles = 2

    func input(for files: [URL]) throws -> InputRequest? {
        .choice(title: "Join photos", hint: "They go in the order of their names.", choices: [
            Choice(id: Layout.long.rawValue, title: "Below each other", symbol: "rectangle.split.1x2"),
            Choice(id: Layout.wide.rawValue, title: "Side by side", symbol: "rectangle.split.2x1"),
            Choice(id: Layout.grid.rawValue, title: "Grid", symbol: "square.grid.2x2"),
        ], button: "Join")
    }

    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        let ordered = files.sorted {
            let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
        var good: [Part] = [], failures: [ConversionResult] = []
        for (number, file) in ordered.enumerated() {
            let part: Result<Part, ConversionError> = ConversionError.catching {
                if job.isCancelled { throw ConversionError.cancelled }
                job.report(Double(number) / Double(ordered.count) / 2, "Reading the photos")
                try Inputs.check(file)
                let image = try Photo(file, format: .png).image
                return Part(file: file, size: CGSize(width: image.width, height: image.height), transparent: image.hasTransparency, space: image.colorSpace)
            }
            switch part {
            case .success(let part): good.append(part)
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        guard good.count >= minimumFiles else {
            return failures + good.map { ConversionResult(source: $0.file, outcome: .failure(.noPhotosToJoin)) }
        }
        return [ConversionResult(source: good[0].file, outcome: ConversionError.catching { try join(good, job: job) })] + failures
    }

    /// Only the facts, because many photos at full size don't fit in memory together.
    private struct Part { let file: URL, size: CGSize, transparent: Bool, space: CGColorSpace? }

    private func join(_ parts: [Part], job: Job) throws -> Output {
        guard let layout = Layout(rawValue: try job.choice()) else { throw ConversionError.photoFailed }
        let plan = Self.plan(parts.map(\.size), layout, gap: Self.gaps[job.setting("gap")])
        let png = parts.allSatisfy { $0.file.pathExtension.lowercased() == "png" }
        let space = parts.allSatisfy { $0.space == parts[0].space } ? parts[0].space : nil
        let canvas = try Canvas(width: Int(plan.size.width), height: Int(plan.size.height), space: space, transparent: png && parts.contains(where: \.transparent))
        for (number, part) in parts.enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(0.5 + Double(number) / Double(parts.count) / 2, "Joining the photos")
            try autoreleasepool { canvas.draw(try Photo(part.file, format: png ? .png : .jpg).image, in: plan.boxes[number], filling: true) }
        }
        let format: PhotoFormat = png ? .png : .jpg
        let data = try Photo(plain: canvas.image()).encoded(as: format, quality: 0.92, job: job)
        return Output(url: try job.save(data, in: parts[0].file.deletingLastPathComponent(), name: "Joined", type: format.rawValue))
    }

    /// Where each photo goes, counted from the top left, in whole pixels.
    static func plan(_ sizes: [CGSize], _ layout: Layout, gap: Double? = nil) -> (size: CGSize, boxes: [CGRect]) {
        if layout == .grid { return grid(sizes, gap: gap) }
        // Side by side is the same thing turned over.
        let sizes = layout == .long ? sizes : sizes.map { CGSize(width: $0.height, height: $0.width) }
        let shared = min(sizes.map(\.width).max() ?? 1, 3000)
        let between = gap ?? 0, total = sizes.reduce(shared * between * Double(sizes.count - 1)) { $0 + shared * $1.height / $1.width }
        // JPG ends at 65535, and few programs open pictures that long.
        let scale = min(1, 30_000 / total, (Double(ResizePhoto.mostPixels) / (shared * total)).squareRoot())
        let width = max(1, (shared * scale).rounded())
        var end = 0.0, boxes: [CGRect] = []
        for size in sizes {
            let height = max(1, (width * size.height / size.width).rounded())
            if !boxes.isEmpty { end += (width * between).rounded() }
            boxes.append(CGRect(x: 0, y: end, width: width, height: height))
            end += height
        }
        if layout == .long { return (CGSize(width: width, height: end), boxes) }
        return (CGSize(width: end, height: width), boxes.map { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) })
    }

    /// Equal cells with a thin line between them, or a wider gap. Photos of one shape stay whole; a mixture is cropped to squares.
    private static func grid(_ sizes: [CGSize], gap: Double?) -> (size: CGSize, boxes: [CGRect]) {
        let columns = Int(Double(sizes.count).squareRoot().rounded(.up)), rows = (sizes.count + columns - 1) / columns
        let shapes = sizes.map { $0.width / $0.height }
        let shape = shapes.max()! / shapes.min()! < 1.02 ? shapes[0] : 1
        let biggest = sizes.map { max($0.width, $0.height) }.max()!
        let side = min(biggest, 8000 / Double(columns))
        let width = max(1, (shape >= 1 ? side : side * shape).rounded()), height = max(1, (shape >= 1 ? side / shape : side).rounded())
        let gap = max(2, (side * (gap ?? 1 / 60)).rounded())
        let whole = CGSize(width: Double(columns) * (width + gap) - gap, height: Double(rows) * (height + gap) - gap)
        let boxes = sizes.indices.map { index -> CGRect in
            let row = index / columns, inRow = min(columns, sizes.count - row * columns)
            // A last row that isn't full goes in the middle.
            let start = ((whole.width - (Double(inRow) * (width + gap) - gap)) / 2).rounded()
            return CGRect(x: start + Double(index % columns) * (width + gap), y: Double(row) * (height + gap), width: width, height: height)
        }
        return (whole, boxes)
    }
}

extension ConversionError {
    static let noPhotosToJoin = ConversionError("joining needs at least two readable photos")
}
