import ConverterCore
import CoreImage
import Foundation
import ImagePDF
import Vision

/// Keeps what the photo is of, such as a person, pet or object, and makes the rest see-through.
/// macOS finds the subject itself, as when you hold down on a photo in Preview.
struct CutOut: FileConverter {
    let info = ConverterInfo(
        id: "cut-out", option: WheelOption(id: "cut-out", title: "Cut out", symbol: "person.and.background.dotted", order: 230,
                                           failureTitle: "Couldn't remove the background from {files}", group: .tools),
        accepts: ImagePDF.types.filter { $0 != "gif" }, produces: ["png"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: .png)
        job.report(nil, "Finding the subject")
        let result = try photo.replacing(image: cutOut(photo.image)).encoded(as: .png, quality: 1, job: job)
        return Output(url: try job.save(result, in: file.deletingLastPathComponent(), name: "\(file.baseName) cut out", type: "png"))
    }

    private func cutOut(_ image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        do { try handler.perform([request]) } catch { throw ConversionError.cutOutFailed }
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw ConversionError.noSubject }
        guard let mask = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { throw ConversionError.cutOutFailed }
        let picture = CIImage(cgImage: image)
        let clear = CIImage(color: .clear).cropped(to: picture.extent)
        let result = picture.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()])])
        guard let done = CIContext().createCGImage(result, from: picture.extent, format: .RGBA8, colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        else { throw ConversionError.photoFailed }
        return done
    }
}

extension ConversionError {
    static let noSubject = ConversionError("nothing in it stands out clearly from the background")
    static let cutOutFailed = ConversionError("the background couldn't be removed")
}
