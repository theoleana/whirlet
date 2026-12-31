import ConverterCore
import Foundation
import ImagePDF

/// The user picks how big the copy may be.
struct LimitPhoto: FileConverter {
    let info = ConverterInfo(
        id: "photo-size-limit", option: .sizeLimit,
        accepts: ImagePDF.types.filter { $0 != "gif" },  // It would lose its movement.
        produces: ["jpg", "heic", "webp"], tools: [Photo.cwebp])

    func input(for files: [URL]) throws -> InputRequest? { .sizeLimit() }

    func convert(_ file: URL, job: Job) throws -> Output {
        try PhotoSizeLimit(limit: job.sizeLimit()).convert(file, job: job)
    }
}

/// Makes a photo fit under a number of bytes, losing as little as possible: first quality, then pixels.
struct PhotoSizeLimit {
    /// 1 MB is 1,000,000 bytes, as in Finder.
    let limit: Int

    /// Below this quality, fewer pixels look better than more of them.
    private static let lowest = 0.45, highest = 0.92

    func convert(_ file: URL, job: Job) throws -> Output {
        guard try PhotoResult.size(of: file) > limit else { throw ConversionError.photoFits }
        let format = try self.format(for: file)
        let data = try fit(Photo(file, format: format), format, job)
        return try PhotoResult.save(data, original: file, format: format, job: job)
    }

    /// JPG, HEIC and WebP stay what they are. The rest become JPG, or WebP if something is see-through.
    private func format(for file: URL) throws -> PhotoFormat {
        switch file.pathExtension.lowercased() {
        case "heic", "heif": return .heic
        case "webp": return .webp
        case "jpg", "jpeg", "jpe": return .jpg
        default: return try Photo(file, format: .png).image.hasTransparency ? .webp : .jpg
        }
    }

    private func fit(_ photo: Photo, _ format: PhotoFormat, _ job: Job) throws -> Data {
        var scale = 1.0
        while Double(max(photo.image.width, photo.image.height)) * scale >= 64 {
            let smaller = try photo.scaled(by: scale)
            let lowest = try smaller.encoded(as: format, quality: Self.lowest, job: job)
            if lowest.count <= limit { return try best(smaller, format, fallback: lowest, job) }
            // Size follows the number of pixels, roughly; aim a little under, and always make progress.
            scale *= min(0.85, (Double(limit) / Double(lowest.count)).squareRoot() * 0.98)
        }
        throw ConversionError.photoLimitTooSmall
    }

    /// The highest quality that still fits.
    private func best(_ photo: Photo, _ format: PhotoFormat, fallback: Data, _ job: Job) throws -> Data {
        var low = Self.lowest, high = Self.highest, found = fallback
        for _ in 0..<5 {
            let middle = (low + high) / 2
            let data = try autoreleasepool { try photo.encoded(as: format, quality: middle, job: job) }
            if data.count <= limit { (low, found) = (middle, data) } else { high = middle }
        }
        return found
    }
}

extension ConversionError {
    static let photoFits = ConversionError.nothingToDo("it's already under that size, so nothing was saved")
    static let photoLimitTooSmall = ConversionError("it can't be made that small, so try a higher limit")
}
