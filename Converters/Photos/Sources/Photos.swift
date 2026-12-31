import ConverterCore
import Foundation
import ImagePDF

public let converters: [any Converter] = [
    ConvertPhoto(id: "photo-to-jpg", option: .jpg, format: .jpg, skipping: ["jpg", "jpeg", "jpe"]),
    ConvertPhoto(id: "photo-to-png", option: .png, format: .png, skipping: ["png"]),
    ShrinkPhoto(format: .jpg, order: 510),
    ShrinkPhoto(format: .heic, order: 520),
    ShrinkPhoto(format: .webp, order: 530),
    LimitPhoto(), CutOut(), NoLocation(), PhotoText(),
    ResizePhoto(), EnlargePhoto(), JoinPhotos(), SVGToPNG(), AppIcon(),
]

/// Another file type at full size: for example an iPhone's HEIC to JPG.
struct ConvertPhoto: FileConverter {
    let info: ConverterInfo
    private let format: PhotoFormat

    init(id: String, option: WheelOption, format: PhotoFormat, skipping: [String]) {
        info = ConverterInfo(id: id, option: option, accepts: ImagePDF.types.filter { !skipping.contains($0) }, produces: [format.rawValue], settings: format == .jpg ? [
            ConverterSetting(id: "quality", title: "JPG quality", choices: [.init("smaller", "Smaller", "75%"), .init("high", "High", "92%"), .init("best", "Best", "100%")],
                             usual: "high", note: "How much detail photos keep."),
        ] : [])
        self.format = format
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: format)
        // PNG never loses anything, so it has no such setting.
        let choices = ["smaller": 0.75, "best": 1.0], quality = format == .jpg ? choices[job.setting("quality")] ?? 0.92 : 1
        return Output(url: try job.save(photo.encoded(as: format, quality: quality, job: job), beside: file, type: format.rawValue))
    }
}

/// A clearly smaller copy that still looks the same on a screen.
struct ShrinkPhoto: FileConverter {
    let info: ConverterInfo
    private let format: PhotoFormat

    /// Enough for a full-screen picture or an A4 print. Only larger photos lose pixels.
    static let longestSide = 4000

    init(format: PhotoFormat, order: Int) {
        self.format = format
        info = ConverterInfo(
            id: "small-\(format.rawValue)",
            option: WheelOption(id: "small-\(format.rawValue)", title: "Small \(format.title)", symbol: "photo.badge.arrow.down", order: order,
                                failureTitle: "Couldn't make {files} smaller"),
            accepts: ImagePDF.types.filter { $0 != "gif" },  // It would lose its movement.
            produces: [format.rawValue], tools: format == .webp ? [Photo.cwebp] : [],
            settings: [ConverterSetting(id: "size", title: "Small \(format.title) size", choices: [
                .init("smaller", "Smaller", "up to 2000 pixels"), .init("standard", "Standard", "up to 4000 pixels"), .init("full", "Full", "all pixels"),
            ], usual: "standard", note: "The longer side of the photo.")])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: format)
        let side = ["smaller": 2000, "full": .max][job.setting("size")] ?? Self.longestSide
        let smaller = try photo.scaled(toFit: side).encoded(as: format, quality: format.smallQuality, job: job)
        return try PhotoResult.save(smaller, original: file, format: format, job: job)
    }
}

enum PhotoResult {
    static func save(_ data: Data, original: URL, format: PhotoFormat, job: Job) throws -> Output {
        let before = try size(of: original)
        // A saving under 3% isn't worth a second file.
        guard Double(data.count) < Double(before) * 0.97 else { throw ConversionError.photoAlreadySmall }
        let url = try job.save(data, in: original.deletingLastPathComponent(), name: "\(original.baseName) compressed", type: format.rawValue)
        return Output(url: url, note: "\(words(before)) → \(words(data.count))")
    }

    static func size(of file: URL) throws -> Int { try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 }
    static func words(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static let photoAlreadySmall = ConversionError.nothingToDo("it's already about as small as it gets, so nothing was saved")
}
