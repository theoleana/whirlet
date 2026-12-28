import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF
import ImageIO

/// Everything an app needs from one picture: a Mac icon file and square PNGs, the largest of which is what Xcode and the App Store ask for.
struct AppIcon: FileConverter {
    private static let iconutil = Tool.system("/usr/bin/iconutil")
    static let sides = [16, 32, 64, 128, 256, 512, 1024]

    let info = ConverterInfo(
        id: "app-icon", option: WheelOption(id: "app-icon", title: "App icon", symbol: "app.badge", order: 540, failureTitle: "Couldn't make an icon from {files}"),
        accepts: ImagePDF.types.filter { $0 != "gif" } + ["svg"], produces: ["icns", "png"], tools: [iconutil, SVG.resvg])

    func convert(_ file: URL, job: Job) throws -> Output {
        let isSVG = file.pathExtension.lowercased() == "svg"
        let picture = isSVG ? try drawing(file, job: job) : try Photo(file, format: .png).image
        var pictures: [Int: Data] = [:]
        for side in Self.sides {
            // A photo fills the square. A logo on a transparent background must stay whole.
            let canvas = try Canvas(width: side, height: side, space: CGColorSpace(name: CGColorSpace.sRGB), transparent: picture.hasTransparency)
            canvas.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side), filling: !picture.hasTransparency)
            pictures[side] = try Photo(plain: canvas.image()).encoded(as: .png, quality: 1, job: job)
        }
        let icon = try macIcon(pictures, job: job)
        var output = try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) icon") { save in
            try save(icon, file.baseName, "icns")
            for side in Self.sides { try save(pictures[side]!, "\(file.baseName) \(side)", "png") }
        }
        let shortest = min(picture.width, picture.height)
        if !isSVG, shortest < 512 { output.note = "The picture is small, so the large sizes look soft" }
        return output
    }

    private func drawing(_ file: URL, job: Job) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(try SVG(file).png(longest: 1024, job: job) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ConversionError.svgFailed }
        return image
    }

    private func macIcon(_ pictures: [Int: Data], job: Job) throws -> Data {
        try job.withTemporaryFolder { folder in
            let set = folder.appendingPathComponent("icon.iconset"), result = folder.appendingPathComponent("icon.icns")
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: false)
            for side in [16, 32, 128, 256, 512] {
                try pictures[side]!.write(to: set.appendingPathComponent("icon_\(side)x\(side).png"))
                try pictures[side * 2]!.write(to: set.appendingPathComponent("icon_\(side)x\(side)@2x.png"))
            }
            let run = try job.run(Self.iconutil.locate(), ["-c", "icns", set.path, "-o", result.path], timeout: 60)
            guard run.status == 0, let data = try? Data(contentsOf: result), !data.isEmpty else { throw ConversionError.photoFailed }
            return data
        }
    }
}
