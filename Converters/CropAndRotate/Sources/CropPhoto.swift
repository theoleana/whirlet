import ConverterCore
import Foundation
import ImagePDF

struct CropPhoto: FileConverter {
    let info = ConverterInfo(
        id: "crop-photo", option: Crop.option,
        accepts: ImagePDF.types.filter { $0 != "gif" },  // It would lose its movement.
        produces: ["jpg", "png", "heic", "webp"], tools: [PhotoFile.cwebp], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError("one photo at a time") }
        let photo = try PhotoFile(files[0])
        return .crop(of: files[0], hint: Crop.hint, size: photo.size) { _, side in try photo.preview(side) }
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try PhotoFile(file), crop = try Crop.answer(job, size: photo.size)
        let picture = try photo.cropped(crop)
        if job.isCancelled { throw ConversionError.cancelled }
        let data = try photo.encoded(picture, job: job)
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: Crop.name(file.baseName, crop), type: photo.format.rawValue)
        return Output(url: url, note: "\(Int(photo.size.width)) × \(Int(photo.size.height)) → \(picture.width) × \(picture.height)")
    }
}
