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
        accepts: ImagePDF.types.filter { $0 != "gif" }, produces: ["png"], settings: [
            ConverterSetting(id: "background", title: "Background", choices: [.init("clear", "See-through", "to put on others"), .init("white", "White", "plain")], usual: "clear"),
            ConverterSetting(id: "edges", title: "Size of the cut out", choices: [.init("whole", "Whole photo", "same size"), .init("trimmed", "Trimmed", "just the subject")], usual: "whole"),
        ])

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: .png)
        job.report(nil, "Finding the subject")
        var image = try cutOut(photo.image)
        if job.setting("edges") == "trimmed", let box = Self.subject(in: image), let trimmed = image.cropping(to: box) { image = trimmed }
        if job.setting("background") == "white" {
            let canvas = try Canvas(width: image.width, height: image.height, space: image.colorSpace, transparent: false)
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), filling: true)
            image = try canvas.image()
        }
        let result = try photo.replacing(image: image).encoded(as: .png, quality: 1, job: job)
        return Output(url: try job.save(result, in: file.deletingLastPathComponent(), name: "\(file.baseName) cut out", type: "png"))
    }

    /// Where the picture isn't see-through, counted from the top left. Faint specks don't count.
    static func subject(in image: CGImage) -> CGRect? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * context.bytesPerRow + x] > 25 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        return right < 0 ? nil : CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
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
