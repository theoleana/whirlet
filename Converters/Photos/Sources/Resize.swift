import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF

/// A copy with exactly the width and height the user asks for, or a size that a website wants.
struct ResizePhoto: FileConverter {
    /// Checked against several guides in December 2026. Sizes they disagree about, such as Facebook covers, are left out.
    static let presets = [
        SizePreset(title: "Instagram portrait", width: 1080, height: 1350), SizePreset(title: "Instagram square", width: 1080, height: 1080),
        SizePreset(title: "Story, Reel or TikTok", width: 1080, height: 1920), SizePreset(title: "YouTube thumbnail", width: 1280, height: 720),
        SizePreset(title: "X post", width: 1600, height: 900), SizePreset(title: "X header", width: 1500, height: 500),
        SizePreset(title: "LinkedIn banner", width: 1584, height: 396),
    ]
    /// About 400 MB in memory.
    static let mostPixels = 100_000_000

    let info = ConverterInfo(
        id: "resize", option: WheelOption(id: "resize", title: "Resize", symbol: "arrow.up.left.and.arrow.down.right", order: 240,
                                          failureTitle: "Couldn't resize {files}", group: .tools),
        accepts: ImagePDF.types.filter { $0 != "gif" }, produces: ["jpg", "png", "heic", "webp"], tools: [Photo.cwebp])

    func input(for files: [URL]) throws -> InputRequest? {
        let original = files.count == 1 ? (try? Photo(files[0], format: .png)).map { ($0.image.width, $0.image.height) } : nil
        return .pictureSize(title: "Resize", hint: files.count > 1 ? "Every photo gets this size." : nil, presets: Self.presets, original: original, button: "Resize") { size in
            guard let width = size.width, let height = size.height else { return nil }
            return width * height > Self.mostPixels ? "That's too big. Try 10000 × 10000 or less." : nil
        }
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let wanted = try job.pictureSize()
        let (photo, format) = try PhotoFormat.reading(file)
        let before = photo.image
        let (width, height) = Self.size(of: before, wanted)
        guard width * height <= Self.mostPixels else { throw ConversionError.photoTooBig }
        guard width != before.width || height != before.height else { throw ConversionError.photoHasThatSize }
        let canvas = try Canvas(width: width, height: height, space: before.colorSpace, transparent: before.hasTransparency)
        canvas.draw(before, in: CGRect(x: 0, y: 0, width: width, height: height), filling: wanted.fit == .crop)
        let data = try photo.replacing(image: canvas.image()).encoded(as: format, quality: 0.92, job: job)
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) \(width)x\(height)", type: format.rawValue)
        return Output(url: url, note: "\(before.width) × \(before.height) → \(width) × \(height)")
    }

    /// With one side given, the other follows the photo's shape.
    static func size(of image: CGImage, _ wanted: PictureSize) -> (Int, Int) {
        let shape = Double(image.width) / Double(image.height)
        let width = wanted.width ?? max(1, Int((Double(wanted.height ?? image.height) * shape).rounded()))
        return (width, wanted.height ?? max(1, Int((Double(width) / shape).rounded())))
    }
}

extension ConversionError {
    static let photoTooBig = ConversionError("the result would be too big")
    static let photoHasThatSize = ConversionError.nothingToDo("it already has that size, so nothing was saved")
}
