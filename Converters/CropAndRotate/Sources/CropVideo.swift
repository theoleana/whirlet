import ConverterCore
import CoreGraphics
import Foundation
import ImageIO

struct CropVideo: FileConverter {
    /// Not .ts, which is also used for program code.
    static let types = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "3gp"]

    let info = ConverterInfo(id: "crop-video", option: Crop.option, accepts: types, produces: ["mp4"], tools: [VideoFile.ffmpeg], oneFileOnly: true)

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 1 else { throw ConversionError("one video at a time") }
        let video = try VideoFile(files[0], job: Job())
        return .crop(of: files[0], hint: Crop.hint, size: video.size, length: video.length ?? 0) { seconds, side in try video.picture(at: seconds, side: side, job: Job()) }
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let video = try VideoFile(file, job: job), crop = try Crop.answer(job, size: video.size)
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("video.mp4")
            try video.save(crop, to: result, job: job)
            let made = try VideoFile(result, job: job)
            // A result much shorter than the original means the original was cut off.
            if let before = video.length, let after = made.length, after < before * 0.95 - 1 { throw ConversionError.damaged }
            let url = try job.save(fileAt: result, in: file.deletingLastPathComponent(), name: Crop.name(file.baseName, crop), type: "mp4")
            return Output(url: url, note: "\(Int(video.size.width)) × \(Int(video.size.height)) → \(Int(made.size.width)) × \(Int(made.size.height))")
        }
    }
}
