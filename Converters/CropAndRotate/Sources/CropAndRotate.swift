import ConverterCore
import CoreGraphics

public let converters: [any Converter] = [CropPhoto(), CropVideo()]

enum Crop {
    static let option = WheelOption(id: "crop", title: "Crop", symbol: "crop.rotate", order: 235, failureTitle: "Couldn't crop {files}", group: .tools)
    static let hint = "Drag the corners, or the picture under the frame. Your original stays as it is."

    /// Such as "beach cropped", or "beach turned" if all of the picture is still there.
    static func name(_ base: String, _ crop: PictureCrop) -> String { "\(base) \(crop.angle == 0 && crop.rect == PictureCrop.whole ? "turned" : "cropped")" }

    /// The answer, checked against the picture as it is now.
    static func answer(_ job: Job, size: CGSize) throws -> PictureCrop {
        let crop = try job.crop()
        guard crop.problem(in: size) == nil else { throw ConversionError.pictureChanged }
        guard !crop.changesNothing(in: size) else { throw ConversionError.nothingToCrop }
        return crop
    }
}

extension ConversionError {
    static let pictureChanged = ConversionError("it was changed meanwhile, so drop it again")
    static let nothingToCrop = ConversionError("nothing would change, so nothing was saved")
}
