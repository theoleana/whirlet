import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF
import ImageIO

/// Two or four times as wide and high, with believable detail filled in by Real-ESRGAN, a model that runs on this Mac.
struct EnlargePhoto: FileConverter {
    static let program = Tool.bundled(folder: "Photos", name: "realesrgan", path: "realesrgan-ncnn-vulkan-v0.2.0-macos/realesrgan-ncnn-vulkan")
    static let model = Tool.bundled(folder: "Photos", name: "realesrgan-x4plus-bin", path: "realesrgan-x4plus.bin")
    static let modelShape = Tool.bundled(folder: "Photos", name: "realesrgan-x4plus-param", path: "realesrgan-x4plus.param")

    /// The most pixels the original may have. A 12 megapixel photo takes about 2 minutes on an M4 Pro.
    static let limits = [2: 13_000_000, 4: 4_200_000]

    let info = ConverterInfo(
        id: "enlarge", option: WheelOption(id: "enlarge", title: "Enlarge", symbol: "sparkle.magnifyingglass", order: 250,
                                           failureTitle: "Couldn't enlarge {files}", group: .tools),
        accepts: ImagePDF.types.filter { $0 != "gif" }, produces: ["jpg", "png", "heic", "webp"],
        tools: [Self.program, Self.model, Self.modelShape, Photo.cwebp])

    func input(for files: [URL]) throws -> InputRequest? {
        .choice(title: "Make it larger and sharper", hint: "Large photos can take a few minutes.",
                choices: [Choice(id: "2", title: "2x", symbol: "plus.magnifyingglass"), Choice(id: "4", title: "4x", symbol: "sparkle.magnifyingglass")], button: "Enlarge")
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let times = Int(try job.choice()) ?? 2
        let (photo, format) = try PhotoFormat.reading(file)
        let before = photo.image
        guard before.width * before.height <= Self.limits[times] ?? 0 else { throw times == 4 ? ConversionError.tooLargeFor4x : .largeAlready }
        var after = photo.replacing(image: try enlarged(photo, job: job))
        if times == 2 { after = try after.scaled(by: 0.5) }
        let url = try job.save(after.encoded(as: format, quality: 0.92, job: job), in: file.deletingLastPathComponent(), name: "\(file.baseName) \(times)x", type: format.rawValue)
        return Output(url: url, note: "\(before.width) × \(before.height) → \(after.image.width) × \(after.image.height)")
    }

    /// Always four times: that is what the model was made for, and halving its result looks better than a smaller model.
    private func enlarged(_ photo: Photo, job: Job) throws -> CGImage {
        try job.withTemporaryFolder { folder in
            let input = folder.appendingPathComponent("in.png"), result = folder.appendingPathComponent("out.png")
            try photo.encoded(as: .png, quality: 1, job: job).write(to: input)
            // The program wants both parts of the model side by side, in a folder that is called models.
            let models = folder.appendingPathComponent("models")
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: false)
            for part in [Self.model, Self.modelShape] {
                let url = try part.locate()
                try FileManager.default.createSymbolicLink(at: models.appendingPathComponent(url.lastPathComponent), withDestinationURL: url)
            }
            job.report(0, "Adding detail")
            let run = try job.run(Self.program.locate(), ["-i", input.path, "-o", result.path, "-n", "realesrgan-x4plus", "-s", "4", "-m", models.path], timeout: 3600) { line in
                if line.hasSuffix("%"), let percent = Double(line.dropLast()) { job.report(percent / 100, "Adding detail") }
            }
            let expected = (photo.image.width * 4, photo.image.height * 4)
            guard run.status == 0, let data = try? Data(contentsOf: result), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil), (image.width, image.height) == expected
            else { throw ConversionError.enlargeFailed }
            // It works with the bare numbers and forgets which colours they stand for.
            guard let space = photo.image.colorSpace, let coloured = image.copy(colorSpace: space) else { return image }
            return coloured
        }
    }
}

extension ConversionError {
    static let largeAlready = ConversionError.nothingToDo("it's already large; this works up to 13 megapixels")
    static let tooLargeFor4x = ConversionError("it's too large for 4x, which works up to 4 megapixels, so try 2x")
    static let enlargeFailed = ConversionError("this Mac couldn't enlarge it")
}
